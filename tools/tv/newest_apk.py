"""Prints the newest matching APK in a GitHub releases list (JSON on stdin).

  newest_apk.py <include_pre> [<name regex>]

<include_pre> == "true" includes pre-releases. With a regex, exactly one asset must match it, so the wrong
APK (e.g. Tazama Link for the phone) is never installed on the TV. Without one, the armeabi-v7a APK
(what a Chromecast runs) is preferred, else the first APK.
Releases are ordered by publish time (GitHub lists them by creation). Prints two tab-separated fields:
the APK URL and the URL of the release's SHA256SUMS asset (empty when it has none). Exits 1 if nothing matches.
"""
import json
import re
import sys


def pick(releases, include_pre, pattern=None):
    ordered = sorted(
        (r for r in releases if not r.get("draft") and (include_pre or not r.get("prerelease"))),
        key=lambda r: r.get("published_at") or "",
        reverse=True,
    )
    for release in ordered:
        assets = release.get("assets", [])
        apks = [a for a in assets if a["name"].endswith(".apk")]
        if pattern:
            apks = [a for a in apks if re.search(pattern, a["name"])]
            if len(apks) != 1:
                continue
        elif not apks:
            continue
        else:
            apks = [a for a in apks if "armeabi-v7a" in a["name"]] or apks
        sums = next((a["browser_download_url"] for a in assets if a["name"] == "SHA256SUMS"), "")
        return apks[0]["browser_download_url"], sums
    return None


def main():
    include_pre = len(sys.argv) > 1 and sys.argv[1] == "true"
    pattern = sys.argv[2] if len(sys.argv) > 2 else None
    found = pick(json.load(sys.stdin), include_pre, pattern)
    if found is None:
        print("No matching APK in the releases" + (f" (pattern {pattern})" if pattern else ""), file=sys.stderr)
        sys.exit(1)
    print("\t".join(found))


if __name__ == "__main__":
    main()
