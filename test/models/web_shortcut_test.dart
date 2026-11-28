import 'package:flauncher/models/web_shortcut.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeUrl', () {
    test('adds https when missing', () {
      expect(WebShortcut.normalizeUrl(' svtplay.se '), 'https://svtplay.se');
    });
    test('keeps http and https', () {
      expect(WebShortcut.normalizeUrl('http://example.com/a?b=1'), 'http://example.com/a?b=1');
    });
    test('rejects other schemes and empty input', () {
      expect(WebShortcut.normalizeUrl('ftp://example.com'), isNull);
      expect(WebShortcut.normalizeUrl('   '), isNull);
    });
  });

  test('packageName round trip', () {
    final s = WebShortcut(id: 'abc', name: 'A', url: 'https://a.se');
    expect(WebShortcut.isWebPackage(s.packageName), isTrue);
    expect(WebShortcut.idOf(s.packageName), 'abc');
    expect(WebShortcut.idOf('com.example.app'), isNull);
    expect(WebShortcut.fromJson(s.toJson()).url, 'https://a.se');
  });

  test('icon candidates prefer apple-touch-icon, then larger, skip svg', () {
    const html = '''
      <link rel="icon" href="/small.png" sizes="16x16">
      <link rel="icon" type="image/svg+xml" href="/logo.svg">
      <link rel='icon' href='https://cdn.example.com/big.png' sizes='192x192'>
      <link rel="apple-touch-icon" href="touch.png">
      <link rel="stylesheet" href="/style.css">''';
    final result = webIconCandidates(html, Uri.parse('https://example.com/start/'));
    expect(result.map((u) => u.toString()).toList(), [
      'https://example.com/start/touch.png',
      'https://cdn.example.com/big.png',
      'https://example.com/small.png',
    ]);
  });
}
