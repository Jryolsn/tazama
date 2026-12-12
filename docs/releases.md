# Releases and Obtainium

CI (`.github/workflows/build-apk.yml`) publishes the TV app and Tazama Link (phone) as **separate
GitHub releases** in this repository:

| App  | Tag                  | Release title              | APK                                      |
|------|----------------------|----------------------------|------------------------------------------|
| TV   | `vX.Y.N[-dev]`       | `Tazama X.Y.N[-dev]`       | `tazama-tv-X.Y.N[-dev]-armeabi-v7a.apk`  |
| Link | `link-vX.Y.N[-dev]`  | `Tazama Link X.Y.N[-dev]`  | `tazama-link-X.Y.N[-dev]-arm64-v8a.apk`  |

- `dev` publishes pre-releases (`-dev`), `main` publishes releases.
- An app is only released when its own files changed since its last release on that branch:
  `camera-app/` is Link, everything else that ships is the TV app (tests, docs and tools don't count).
  The signing script and the old keystore count for both. A manual run (`workflow_dispatch`) on
  dev/main releases both.
- Tests (`flutter analyze`, `flutter test`) gate every dev/main release.
- Older dev pre-releases are pruned to the 10 newest per app.

## Version scheme

`versionName` = `VERSION_BASE.N[-dev]`, `versionCode` = `5000 + N`, where N is the workflow run
number. N is shared by dev, main, TV and Link, so codes only go up. Never change the scheme so that
codes go down: Android refuses a lower versionCode ("App not installed").

Releases are published one at a time (`publish-releases` concurrency group). A run that finishes
after a newer run already published that app skips publishing, so an older build never becomes the
newest release. Re-running a failed publish job replaces the asset instead of failing on the tag.

## Obtainium per device

Add `https://github.com/Jryolsn/tazama` and set these under the app's additional options:

| Device              | Include prereleases | Filter release titles by regular expression | Filter APKs by regular expression      |
|---------------------|---------------------|---------------------------------------------|----------------------------------------|
| Test TV             | on                  | `^Tazama \d`                                | `^tazama-(tv-)?\d.*armeabi-v7a\.apk$`  |
| Main TV             | off                 | `^Tazama \d`                                | `^tazama-(tv-)?\d.*armeabi-v7a\.apk$`  |
| Phone (Tazama Link) | on (off for main)   | `^Tazama Link`                              | `^tazama-(link\|camera)-.*\.apk$`      |

The title filter is what keeps the apps apart: without it Obtainium looks at the newest release only,
which may belong to the other app. The APK filters also match the older release names
(`tazama-<ver>-armeabi-v7a.apk`, `tazama-camera-<ver>-arm64-v8a.apk`), so they can be set before
the first split release appears.

`tools/tv/setup-tv.sh` and the in-app updater (`lib/providers/update_service.dart`, off in CI builds)
pick only the TV APK and skip Link releases.
