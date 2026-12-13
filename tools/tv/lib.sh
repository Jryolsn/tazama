# shellcheck shell=bash
# Shared helpers for the TV scripts. Sourced, not run.
# shellcheck disable=SC2034  # used by the scripts that source this file
#
# Pick the TV with TV_SERIAL (as `adb devices` shows it, e.g. over USB) or TV_HOST (Wi-Fi, e.g. <ip>
# or <ip>:<port>).
if [[ -n "${TV_SERIAL:-}" ]]; then
    TV="$TV_SERIAL"
    USE_WIFI=false
else
    : "${TV_HOST:?Set TV_SERIAL (from adb devices) or TV_HOST (IP of the TV)}"
    case "$TV_HOST" in *:*) TV="$TV_HOST" ;; *) TV="$TV_HOST:5555" ;; esac
    USE_WIFI=true
fi

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TAZAMA="com.jryolsn.tazama"
# Class names keep the upstream com.omeda.arc namespace; renaming them would turn the accessibility service off.
TAZAMA_HOME="$TAZAMA/com.omeda.arc.MainActivity"
TAZAMA_A11Y="$TAZAMA/com.omeda.arc.ArcAccessibilityService"
TAZAMA_REPO="Jryolsn/tazama"
# The TV APK in a Tazama release (the other one is Tazama Link for the phone).
TAZAMA_APK_PATTERN='^tazama-(tv-)?[0-9].*-armeabi-v7a\.apk$'
CASTFIX="com.thayford.castfix"
CASTFIX_REPO="thayford/castfix"
STOCK_HOME="com.google.android.apps.tv.launcherx"
SETUP_WIZARD="com.google.android.tungsten.setupwraith"

tv() {
    # </dev/null: otherwise adb eats the rest of a while-read loop's input.
    adb -s "$TV" shell "$@" </dev/null | tr -d '\r'
}

ensure_connected() {
    [[ "$USE_WIFI" == true ]] && { adb connect "$TV" >/dev/null 2>&1 || true; }
    if ! adb -s "$TV" get-state >/dev/null 2>&1; then
        echo "Can't reach $TV. Run 'adb connect $TV' (or plug in USB) and allow it on the TV." >&2
        exit 1
    fi
    STATE="$TOOLS/state/$(tv getprop ro.serialno)"
    mkdir -p "$STATE"
}

# Package names in a list file, without comments and blank lines.
read_list() {
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$1" | grep -v '^$' || true
}

# Package names, one per line: all | disabled | enabled | system | user
packages() {
    local flag=""
    case "$1" in
        disabled) flag="-d" ;;
        enabled) flag="-e" ;;
        system) flag="-s" ;;
        user) flag="-3" ;;
    esac
    tv pm list packages $flag | sed 's/^package://' | sort
}

has_package() { packages all | grep -qx "$1"; }

home_activity() {
    tv cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -n 1
}

confirm() {
    local answer
    read -r -p "$1 [y/N] " answer </dev/tty
    [[ "$answer" == y || "$answer" == Y ]]
}

sha256_of() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

# Downloads the newest APK asset of a GitHub repo's releases to $2. $3=true includes pre-releases,
# $4 is a regex the asset name must match. Checks it against the release's SHA256SUMS when there is one,
# and prints the signing certificate when apksigner is on PATH.
download_release_apk() {
    local repo="$1" out="$2" pre="${3:-false}" pattern="${4:-}" found url sums name expected actual
    found=$(curl -fsSL "https://api.github.com/repos/$repo/releases?per_page=20" |
        python3 "$TOOLS/newest_apk.py" "$pre" ${pattern:+"$pattern"}) || { echo "No suitable APK in $repo releases." >&2; return 1; }
    IFS=$'\t' read -r url sums <<<"$found"
    echo "Downloading $url"
    curl -fsSL -o "$out" "$url"
    name="${url##*/}"
    if [[ -n "$sums" ]]; then
        expected=$(curl -fsSL "$sums" | awk -v n="$name" '$2 == n || $2 == "*" n {print $1}')
        actual=$(sha256_of "$out")
        if [[ -z "$expected" || "$expected" != "$actual" ]]; then
            echo "Checksum mismatch for $name (expected ${expected:-none}, got $actual). Not installing." >&2
            return 1
        fi
        echo "  SHA-256 matches the release's SHA256SUMS."
    else
        echo "  Warning: the release has no SHA256SUMS, checksum not verified." >&2
    fi
    if command -v apksigner >/dev/null; then
        apksigner verify --print-certs "$out" | grep -i 'SHA-256' || { echo "apksigner rejected $name." >&2; return 1; }
    fi
}
