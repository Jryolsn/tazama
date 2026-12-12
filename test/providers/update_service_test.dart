import 'package:flauncher/providers/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group("isAbiSplitApk", () {
    test("detects ABI-split release assets", () {
      expect(isAbiSplitApk("tazama-tv-1.3.5-arm64-v8a.apk"), isTrue);
      expect(isAbiSplitApk("tazama-tv-1.3.5-armeabi-v7a.apk"), isTrue);
      expect(isAbiSplitApk("tazama-tv-1.3.5-x86_64.apk"), isTrue);
      expect(isAbiSplitApk("tazama-tv-1.3.5-x86.apk"), isTrue);
    });

    test("treats universal assets as non-split", () {
      expect(isAbiSplitApk("tazama-tv-1.3.5.apk"), isFalse);
      expect(isAbiSplitApk("tazama.apk"), isFalse);
    });
  });

  group("pickReleaseApk", () {
    Map<String, Object> asset(String name, [int size = 100]) =>
        {"name": name, "browser_download_url": "https://example.com/$name", "size": size};

    test("never picks Tazama Link, in either asset order", () {
      final tv = asset("tazama-1.2.0-armeabi-v7a.apk", 42);
      final link = asset("tazama-camera-1.2.0-arm64-v8a.apk");
      for (final assets in [
        [tv, link],
        [link, tv],
      ]) {
        final picked = pickReleaseApk(assets);
        expect(picked?.name, "tazama-1.2.0-armeabi-v7a.apk");
        expect(picked?.size, 42);
      }
      expect(pickReleaseApk([asset("tazama-link-1.3.9-dev-arm64-v8a.apk")]), isNull);
    });

    test("picks the split for the device ABI and never another ABI", () {
      final assets = [asset("tazama-tv-1.3.9-arm64-v8a.apk"), asset("tazama-tv-1.3.9-armeabi-v7a.apk")];
      expect(pickReleaseApk(assets)?.name, "tazama-tv-1.3.9-armeabi-v7a.apk");
      expect(pickReleaseApk(assets, abi: "arm64-v8a")?.name, "tazama-tv-1.3.9-arm64-v8a.apk");
      expect(pickReleaseApk([asset("tazama-tv-1.3.9-arm64-v8a.apk")]), isNull);
    });

    test("prefers a universal APK over splits", () {
      final picked = pickReleaseApk([
        asset("tazama-tv-1.3.9-armeabi-v7a.apk"),
        asset("tazama-link-1.3.9.apk"),
        asset("tazama-tv-1.3.9.apk"),
      ]);
      expect(picked?.name, "tazama-tv-1.3.9.apk");
    });

    test("ignores non-APK and malformed assets", () {
      expect(
          pickReleaseApk([
            "junk",
            {"name": "tazama-tv-1.3.9.apk"},
            asset("SHA256SUMS"),
            asset("tazama-tv-1.3.9-armeabi-v7a.apk"),
          ])?.name,
          "tazama-tv-1.3.9-armeabi-v7a.apk");
    });
  });

  group("safeApkFileName", () {
    test("keeps plain APK names and replaces anything else", () {
      expect(safeApkFileName("tazama-tv-1.3.9-armeabi-v7a.apk", "1.3.9"), "tazama-tv-1.3.9-armeabi-v7a.apk");
      expect(safeApkFileName("../../evil.apk", "1.3.9"), "evil.apk");
      expect(safeApkFileName("notes.txt", "1.3.9"), "tazama-1.3.9.apk");
      expect(safeApkFileName(null, "1.3/9"), "tazama-1.3_9.apk");
      expect(safeApkFileName(".hidden.apk", "1.3.9"), "tazama-1.3.9.apk");
    });
  });

  group("cleanReleaseNotes", () {
    test("returns null for null or whitespace", () {
      expect(cleanReleaseNotes(null), isNull);
      expect(cleanReleaseNotes("   \n\n  "), isNull);
    });

    test("strips VirusTotal report section and comments", () {
      const raw = """
## What's Changed
* Feature A
* Feature B

<!-- virustotal-report -->
## VirusTotal Analysis
| Variant | Status |
| arm64 | Clean |
""";
      final cleaned = cleanReleaseNotes(raw);
      expect(cleaned, contains("* Feature A"));
      expect(cleaned, contains("* Feature B"));
      expect(cleaned, isNot(contains("virustotal")));
      expect(cleaned, isNot(contains("VirusTotal")));
      expect(cleaned, isNot(contains("Clean")));
    });

    test("strips Full Changelog links and simplifies PR/issue URLs", () {
      const raw = """
Arc Launcher v1.0.10

## What's Changed
* Fix crashing on startup by @dev in https://github.com/meddouribadis/arclauncher/pull/43
* Fix icon rendering — https://github.com/meddouribadis/arclauncher/issues/42

**Full Changelog**: https://github.com/meddouribadis/arclauncher/compare/1.0.9...1.0.10
""";
      final cleaned = cleanReleaseNotes(raw);
      expect(cleaned, contains("by @dev (#43)"));
      expect(cleaned, contains("Fix icon rendering — #42"));
      expect(cleaned, isNot(contains("Full Changelog")));
      expect(cleaned, isNot(contains("https://github.com")));
    });
  });
}
