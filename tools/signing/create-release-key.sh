#!/usr/bin/env bash
# One-time: creates the private Tazama signing key on your own computer and stores it as GitHub
# secrets for jryolsn/tazama. Needs only openssl (built into macOS); uses the gh CLI when it is
# installed and signed in, otherwise walks you through pasting the secrets in the browser.
# The key never goes into git. See docs/signing.md.
#
#   tools/signing/create-release-key.sh [folder]   (default ~/tazama-signing)
set -euo pipefail

repo="jryolsn/tazama"
dir="${1:-$HOME/tazama-signing}"

if [ -e "$dir/tazama.p12" ]; then
  echo "$dir/tazama.p12 already exists. Use that key; never make a second one."
  exit 1
fi
mkdir -p "$dir"
chmod 700 "$dir"
umask 077

pass="$(openssl rand -hex 24)"
printf '%s\n' "$pass" > "$dir/password.txt"

export TAZAMA_KEYSTORE_PASS="$pass"
openssl req -x509 -newkey rsa:4096 -sha256 -nodes -days 10950 -subj "/CN=Tazama" \
  -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
openssl pkcs12 -export -name tazama -inkey "$dir/key.pem" -in "$dir/cert.pem" \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -passout env:TAZAMA_KEYSTORE_PASS -out "$dir/tazama.p12"
rm -f "$dir/key.pem"
openssl base64 -A -in "$dir/tazama.p12" > "$dir/tazama.p12.b64"

echo "Key created in $dir (tazama.p12 + password.txt)."
echo "Certificate SHA-256: $(openssl x509 -in "$dir/cert.pem" -noout -fingerprint -sha256 | cut -d= -f2)"
echo

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  gh secret set TAZAMA_KEYSTORE_B64 -R "$repo" < "$dir/tazama.p12.b64"
  printf '%s' "$pass" | gh secret set TAZAMA_KEYSTORE_PASS -R "$repo"
  echo "Secrets TAZAMA_KEYSTORE_B64 and TAZAMA_KEYSTORE_PASS set on $repo."
elif command -v pbcopy >/dev/null 2>&1; then
  url="https://github.com/$repo/settings/secrets/actions/new"
  echo "Open $url"
  pbcopy < "$dir/tazama.p12.b64"
  echo "1) Name: TAZAMA_KEYSTORE_B64  Secret: paste (it is on the clipboard now), then Add secret."
  read -r -p "   Press Enter when done... " _
  printf '%s' "$pass" | pbcopy
  echo "2) New secret again. Name: TAZAMA_KEYSTORE_PASS  Secret: paste, then Add secret."
  read -r -p "   Press Enter when done... " _
  printf '' | pbcopy
else
  echo "Add two secrets at https://github.com/$repo/settings/secrets/actions/new :"
  echo "  TAZAMA_KEYSTORE_B64  = contents of $dir/tazama.p12.b64"
  echo "  TAZAMA_KEYSTORE_PASS = contents of $dir/password.txt"
fi
rm -f "$dir/tazama.p12.b64"

echo
echo "IMPORTANT: back up $dir (tazama.p12 + password.txt), for example in your password manager."
echo "If it is lost, no device can be updated again without uninstalling Tazama."
