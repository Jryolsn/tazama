#!/usr/bin/env bash
# Re-signs APKs with the old sideload key plus the private Tazama key, chained by an APK Signature
# Scheme v3 lineage. Devices on the old key update in place, and from then on they only accept
# updates signed with the new key. See docs/signing.md.
#
#   sign-rotated.sh <apk>...   uses TAZAMA_KEYSTORE_B64 and TAZAMA_KEYSTORE_PASS (GitHub secrets)
#
# Without the secrets: dev/main keep the old signature with a warning; other branches run the same
# rotation with a throwaway key on a copy, so the signing path is tested on every build.
set -euo pipefail

old_ks="android/app/sideload.keystore"
build_tools="${ANDROID_HOME:?ANDROID_HOME not set}/build-tools"
apksigner="$build_tools/$(ls "$build_tools" | sort -V | tail -1)/apksigner"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

self_test=false
if [ -z "${TAZAMA_KEYSTORE_B64:-}" ] || [ -z "${TAZAMA_KEYSTORE_PASS:-}" ]; then
  if [ "${GITHUB_REF_NAME:-}" = "dev" ] || [ "${GITHUB_REF_NAME:-}" = "main" ]; then
    echo "::warning::TAZAMA_KEYSTORE_B64/TAZAMA_KEYSTORE_PASS not set; APKs keep the old public sideload key."
    exit 0
  fi
  self_test=true
  echo "No Tazama key on this branch: testing the rotation with a throwaway key."
  TAZAMA_KEYSTORE_PASS="$(openssl rand -hex 16)"
  export TAZAMA_KEYSTORE_PASS
  openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 1 -subj "/CN=Tazama test" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  openssl pkcs12 -export -name tazama -inkey "$work/key.pem" -in "$work/cert.pem" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout env:TAZAMA_KEYSTORE_PASS -out "$work/tazama.p12"
else
  printf '%s' "$TAZAMA_KEYSTORE_B64" | base64 -d > "$work/tazama.p12"
fi

old=(--ks "$old_ks" --ks-pass pass:android --ks-key-alias sideload --key-pass pass:android)
new=(--ks "$work/tazama.p12" --ks-type PKCS12 --ks-key-alias tazama
     --ks-pass env:TAZAMA_KEYSTORE_PASS --key-pass env:TAZAMA_KEYSTORE_PASS)

"$apksigner" rotate --out "$work/tazama.lineage" --old-signer "${old[@]}" --new-signer "${new[@]}"

new_digest="$(keytool -list -v -storetype PKCS12 -keystore "$work/tazama.p12" -alias tazama \
  -storepass "$TAZAMA_KEYSTORE_PASS" | sed -n 's/^[[:space:]]*SHA256: //p' | tr -d ':' | tr 'A-F' 'a-f')"
old_digest="$(keytool -list -v -keystore "$old_ks" -alias sideload -storepass android \
  | sed -n 's/^[[:space:]]*SHA256: //p' | tr -d ':' | tr 'A-F' 'a-f')"
[ -n "$new_digest" ] && [ -n "$old_digest" ] || { echo "Could not read certificate digests"; exit 1; }

for apk in "$@"; do
  out="$work/$(basename "$apk")"
  # Rotation applies from Android 9 (v3.0), not only from Android 13 (apksigner's default).
  "$apksigner" sign --in "$apk" --out "$out" --v4-signing-enabled false \
    --rotation-min-sdk-version 28 --lineage "$work/tazama.lineage" \
    "${old[@]}" --next-signer "${new[@]}"

  verify="$("$apksigner" verify -v --print-certs "$out")"
  lineage="$("$apksigner" lineage --in "$out" --print-certs)"
  echo "$verify" | grep -q "Verified using v3 scheme (APK Signature Scheme v3): true" \
    || { echo "$verify"; echo "::error::$apk has no v3 signature"; exit 1; }
  echo "$verify" | grep -qi "$new_digest" || { echo "$verify"; echo "::error::$apk is not signed with the new key"; exit 1; }
  echo "$lineage" | grep -qi "$old_digest" && echo "$lineage" | grep -qi "$new_digest" \
    || { echo "$lineage"; echo "::error::$apk lineage does not chain old -> new key"; exit 1; }

  if $self_test; then
    echo "Self-test OK for $(basename "$apk") (output discarded)"
  else
    mv "$out" "$apk"
    echo "::notice::Signed $(basename "$apk") with lineage sideload -> Tazama key (SHA-256 $new_digest)"
  fi
done
