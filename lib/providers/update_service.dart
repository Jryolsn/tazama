import 'dart:convert';
import 'dart:io';

import 'package:flauncher/flauncher_channel.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class UpdateResult {
  final bool updateAvailable;
  final String currentVersion;
  final String latestVersion;
  final String? releaseNotes;
  final String? apkUrl;
  final String? apkName;
  final int? apkSize;

  const UpdateResult({
    required this.updateAvailable,
    required this.currentVersion,
    required this.latestVersion,
    this.releaseNotes,
    this.apkUrl,
    this.apkName,
    this.apkSize,
  });
}

class DownloadedApk {
  final String path;
  final String version;

  const DownloadedApk({required this.path, required this.version});
}

/// ABI-split APKs are named like `tazama-tv-1.3.5-armeabi-v7a.apk`.
/// Universal builds omit the ABI suffix (`tazama-tv-1.3.5.apk`).
bool isAbiSplitApk(String name) {
  return RegExp(
    r"-(arm64-v8a|armeabi-v7a|armeabi|x86_64|x86)\.apk$",
    caseSensitive: false,
  ).hasMatch(name);
}

/// The TV app's assets: `tazama-tv-<version>[-<abi>].apk`, or the older `tazama-<version>[-<abi>].apk`.
/// Tazama Link (`tazama-link-*`, `tazama-camera-*`) never matches.
final _tvApkName = RegExp(r"^tazama-(tv-)?\d[^/\\]*\.apk$", caseSensitive: false);

/// Picks the TV app APK for [abi]: a universal APK if there is one, otherwise the split for [abi].
/// Returns null rather than guessing, so the phone app or a wrong-ABI build is never offered.
({String name, String url, int? size})? pickReleaseApk(List<dynamic> assets, {String abi = "armeabi-v7a"}) {
  ({String name, String url, int? size})? split;

  for (final asset in assets) {
    if (asset is! Map) {
      continue;
    }

    final name = asset["name"];
    final downloadUrl = asset["browser_download_url"];
    final size = asset["size"];
    if (name is! String || downloadUrl is! String || !_tvApkName.hasMatch(name)) {
      continue;
    }

    final candidate = (name: name, url: downloadUrl, size: size is int ? size : null);
    if (!isAbiSplitApk(name)) {
      return candidate;
    }
    if (name.toLowerCase().endsWith("-${abi.toLowerCase()}.apk")) {
      split ??= candidate;
    }
  }
  return split;
}

/// Cleans and sanitizes release notes from a GitHub release body:
/// - Strips automated VirusTotal analysis tables and report comments
/// - Shortens GitHub PR and issue URLs to concise references (e.g. #42)
/// - Removes redundant "Full Changelog" URLs
String? cleanReleaseNotes(String? notes) {
  if (notes == null) {
    return null;
  }

  var text = notes;

  final vtIndex = text.indexOf("<!-- virustotal-report -->");
  if (vtIndex != -1) {
    text = text.substring(0, vtIndex);
  }

  final vtHeaderIndex =
      text.indexOf(RegExp(r"^##\s*VirusTotal", multiLine: true));
  if (vtHeaderIndex != -1) {
    text = text.substring(0, vtHeaderIndex);
  }

  // Remove "Full Changelog: https://..." lines
  text = text.replaceAll(
    RegExp(
      r"^\s*\*?\*?Full Changelog\*?\*?:?.*$",
      multiLine: true,
      caseSensitive: false,
    ),
    "",
  );

  // Shorten PR and issue links
  text = text.replaceAllMapped(
    RegExp(r"in https://github\.com/[^/\s]+/[^/\s]+/pull/(\d+)"),
    (m) => "(#${m[1]})",
  );
  text = text.replaceAllMapped(
    RegExp(r"https://github\.com/[^/\s]+/[^/\s]+/(?:issues|pull)/(\d+)"),
    (m) => "#${m[1]}",
  );

  text = text.trim();
  return text.isEmpty ? null : text;
}

/// The server-provided asset name, reduced to a plain `.apk` file name.
String safeApkFileName(String? apkName, String version) {
  final base = (apkName ?? "").split(RegExp(r"[/\\]")).last;
  if (RegExp(r"^[A-Za-z0-9._-]+\.apk$").hasMatch(base) && !base.startsWith(".")) {
    return base;
  }
  return "tazama-${version.replaceAll(RegExp(r"[^A-Za-z0-9._-]"), "_")}.apk";
}

class UpdateService {
  static const String _owner = "Jryolsn";
  static const String _repo = "tazama";
  final FLauncherChannel _fLauncherChannel;

  UpdateService({FLauncherChannel? fLauncherChannel})
      : _fLauncherChannel = fLauncherChannel ?? FLauncherChannel();

  Future<UpdateResult> checkForUpdate() async {
    final packageInfo = await PackageInfo.fromPlatform();
    final currentVersion = packageInfo.version;
    final release = await _fetchLatestStableRelease();

    final latestVersion = _normalizeVersion(release.tagName);
    final updateAvailable = _compareVersions(latestVersion, currentVersion) > 0;

    return UpdateResult(
      updateAvailable: updateAvailable,
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      releaseNotes: cleanReleaseNotes(release.body),
      apkUrl: release.apkDownloadUrl,
      apkName: release.apkName,
      apkSize: release.apkSize,
    );
  }

  static const _userAgent = "Tazama-Updater";

  Future<DownloadedApk> downloadApk(UpdateResult update) async {
    if (!update.updateAvailable || update.apkUrl == null) {
      throw StateError("No update APK available to download.");
    }

    final uri = Uri.parse(update.apkUrl!);
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    File? partFile;
    try {
      final request = await httpClient.getUrl(uri).timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, "application/octet-stream");
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(const Duration(seconds: 30));

      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          "APK download failed with status ${response.statusCode}",
          uri: uri,
        );
      }

      final directory = await getApplicationSupportDirectory();
      final updatesDirectory = Directory("${directory.path}/updates");
      if (await updatesDirectory.exists()) {
        // Keep at most one APK around: storage on the TVs is small.
        await updatesDirectory.delete(recursive: true);
      }
      await updatesDirectory.create(recursive: true);

      final file = File("${updatesDirectory.path}/${safeApkFileName(update.apkName, update.latestVersion)}");
      partFile = File("${file.path}.part");
      // Fails if the connection stalls for 30 s mid-download.
      await response.timeout(const Duration(seconds: 30)).pipe(partFile.openWrite());

      final expected = update.apkSize ?? (response.contentLength >= 0 ? response.contentLength : null);
      final actual = await partFile.length();
      if (expected != null && actual != expected) {
        throw HttpException("APK download incomplete ($actual of $expected bytes)", uri: uri);
      }
      await partFile.rename(file.path);
      partFile = null;
      return DownloadedApk(path: file.path, version: update.latestVersion);
    } finally {
      if (partFile != null && await partFile.exists()) {
        await partFile.delete();
      }
      httpClient.close(force: true);
    }
  }

  Future<bool> installApk(String apkPath) {
    return _fLauncherChannel.installApk(apkPath);
  }

  Future<void> requestInstallUnknownAppsPermission() {
    return _fLauncherChannel.requestInstallUnknownAppsPermission();
  }

  Future<_GitHubRelease> _fetchLatestStableRelease() async {
    final uri =
        Uri.parse("https://api.github.com/repos/$_owner/$_repo/releases");
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 15);

    try {
      final request = await httpClient.getUrl(uri).timeout(const Duration(seconds: 15));
      request.headers
          .set(HttpHeaders.acceptHeader, "application/vnd.github+json");
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);

      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          "GitHub release check failed with status ${response.statusCode}",
          uri: uri,
        );
      }

      final body = await utf8.decodeStream(response.timeout(const Duration(seconds: 30)));
      final parsed = jsonDecode(body);
      if (parsed is! List) {
        throw const FormatException("Unexpected releases response format.");
      }

      for (final releaseData in parsed) {
        if (releaseData is! Map<String, dynamic>) {
          continue;
        }
        if ((releaseData["draft"] as bool?) ?? false) {
          continue;
        }
        if ((releaseData["prerelease"] as bool?) ?? false) {
          continue;
        }

        final tagName = releaseData["tag_name"] as String?;
        final releaseBody = releaseData["body"] as String?;
        final assets = releaseData["assets"];
        if (tagName == null || assets is! List) {
          continue;
        }

        final apk = pickReleaseApk(assets);
        if (apk == null) {
          continue;
        }

        return _GitHubRelease(
          tagName: tagName,
          body: releaseBody,
          apkName: apk.name,
          apkDownloadUrl: apk.url,
          apkSize: apk.size,
        );
      }

      throw StateError("No stable release with an APK asset was found.");
    } finally {
      httpClient.close();
    }
  }

  String _normalizeVersion(String version) {
    var normalized = version.trim();
    if (normalized.startsWith("v") || normalized.startsWith("V")) {
      normalized = normalized.substring(1);
    }
    return normalized;
  }

  int _compareVersions(String left, String right) {
    final leftParts = _versionParts(left);
    final rightParts = _versionParts(right);
    final maxLength = leftParts.length > rightParts.length
        ? leftParts.length
        : rightParts.length;
    for (var i = 0; i < maxLength; i++) {
      final leftValue = i < leftParts.length ? leftParts[i] : 0;
      final rightValue = i < rightParts.length ? rightParts[i] : 0;
      if (leftValue != rightValue) {
        return leftValue.compareTo(rightValue);
      }
    }
    return 0;
  }

  List<int> _versionParts(String version) {
    return _normalizeVersion(version)
        .split(".")
        .map(
            (part) => int.tryParse(part.replaceAll(RegExp(r"[^0-9]"), "")) ?? 0)
        .toList();
  }
}

class _GitHubRelease {
  final String tagName;
  final String? body;
  final String apkName;
  final String apkDownloadUrl;
  final int? apkSize;

  const _GitHubRelease({
    required this.tagName,
    required this.body,
    required this.apkName,
    required this.apkDownloadUrl,
    this.apkSize,
  });
}
