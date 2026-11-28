/// A website the user added to the launcher. It shows up as an app whose package name is
/// [packageName] and opens in Tazama's own WebView (see WebShortcutActivity).
class WebShortcut {
  static const String packagePrefix = 'tazama.web.';

  final String id;
  String name;
  String url;
  bool desktop;

  WebShortcut({required this.id, required this.name, required this.url, this.desktop = false});

  String get packageName => '$packagePrefix$id';

  static bool isWebPackage(String packageName) => packageName.startsWith(packagePrefix);

  static String? idOf(String packageName) =>
      isWebPackage(packageName) ? packageName.substring(packagePrefix.length) : null;

  factory WebShortcut.fromJson(Map<String, dynamic> json) => WebShortcut(
        id: json['id'] as String,
        name: json['name'] as String,
        url: json['url'] as String,
        desktop: json['desktop'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'url': url, 'desktop': desktop};

  /// Map in the same shape as an app from the system, so it goes through the normal app sync.
  Map<String, dynamic> toSystemMap() => {'packageName': packageName, 'name': name, 'version': '', 'sideloaded': false};

  /// Adds https:// when no scheme was typed. Returns null for anything that isn't a web address.
  static String? normalizeUrl(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) return null;
    return uri.toString();
  }
}

/// Icon URLs declared in a page's <link> tags, best first: apple-touch-icon, then the largest icon.
/// SVG icons are skipped (they can't be decoded as images).
List<Uri> webIconCandidates(String html, Uri base) {
  final found = <(int, Uri)>[];
  final attr = (String tag, String name) =>
      RegExp('$name\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))', caseSensitive: false).firstMatch(tag);
  for (final match in RegExp(r'<link\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final tag = match.group(0)!;
    String? value(String name) {
      final m = attr(tag, name);
      return m == null ? null : (m.group(2) ?? m.group(3) ?? m.group(4));
    }

    final rel = value('rel')?.toLowerCase() ?? '';
    final href = value('href');
    if (href == null || href.isEmpty || !rel.contains('icon') || rel.contains('mask')) continue;
    if (href.toLowerCase().split('?').first.endsWith('.svg') || (value('type') ?? '').contains('svg')) continue;
    final uri = Uri.tryParse(href);
    if (uri == null) continue;
    final size = int.tryParse(RegExp(r'(\d+)x\d+').firstMatch(value('sizes') ?? '')?.group(1) ?? '') ?? 0;
    final score = (rel.contains('apple-touch-icon') ? 100000 : 0) + size;
    found.add((score, base.resolveUri(uri)));
  }
  found.sort((a, b) => b.$1.compareTo(a.$1));
  return found.map((e) => e.$2).toList();
}
