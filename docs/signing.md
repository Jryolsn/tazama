# APK signing

## Why

Until December 2026 every Tazama and Tazama Link build was signed only with
`android/app/sideload.keystore` (password `android`). That file is in this public repo, so anyone could
sign an APK that Android would accept as an update of the real app.

## How it works now

1. Gradle still signs with the old sideload key (unchanged, so local builds keep working).
2. CI then runs `.github/scripts/sign-rotated.sh`, which re-signs the APK with the old key **and** the
   private Tazama key, chained by an APK Signature Scheme v3 lineage (`apksigner rotate`). The private
   key comes from the GitHub secrets `TAZAMA_KEYSTORE_B64` and `TAZAMA_KEYSTORE_PASS` and is never in git.
3. A device that has the old build installed accepts this update in place (no uninstall, settings and
   PIN are kept, Obtainium keeps working). From then on Android stores the new key as the app's
   signer and rejects any later update signed only with the old public key.

Rotation is applied from Android 9 (`--rotation-min-sdk-version 28`); the TVs run Android 14.

CI checks every signed APK with `apksigner verify` and `apksigner lineage`. On branches other than
dev/main without the secrets, the same rotation runs with a throwaway key on a copy, as a test. On
dev/main without the secrets, the build keeps the old key and shows a warning.

## One-time setup (owner)

On your own computer, in a clone of this repo:

```sh
tools/signing/create-release-key.sh
```

It creates `~/tazama-signing/` (`tazama.p12`, `password.txt`, `cert.pem`) with openssl and sets the two
secrets with the `gh` CLI, or copies each value to the clipboard and tells you where to paste it
(https://github.com/jryolsn/tazama/settings/secrets/actions). **Back up that folder** (password
manager or encrypted backup). If the key is lost, devices can only get updates again after an uninstall.

## Rolling out to the devices

1. After the secrets are set, push or re-run a build on dev. The release notes stay the same; the
   job log says "Signed ...: sideload -> Tazama key".
2. Test TV first: let Obtainium update to that pre-release. Check that settings and PIN are still there.
3. Then the phone (Tazama Link) and the main TV (it follows releases from main).
4. Check a device: `adb shell dumpsys package com.jryolsn.tazama | grep -A3 signatures` shows the new
   certificate after the update.

### If a device refuses the update

Only a device that was installed from a build with a different key (for example a local debug build)
can hit "signature mismatch" / "App not installed". Then, once:

1. Settings > Apps > Tazama > Uninstall (or `adb uninstall com.jryolsn.tazama`). Tazama settings, PIN
   and desktop are lost; note them first.
2. In Obtainium, install Tazama again. Set it as home app again if asked.

## Later

When every device runs a rotated build, the old key no longer matters for them. It stays in the repo
only so local `--release` builds and older installs keep working.
