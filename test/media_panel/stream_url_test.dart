import 'package:flauncher/media_panel/stream_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('adds rtsp:// when no scheme is given', () {
    expect(cleanStreamUrl(' 192.168.1.20:554/stream2 '), 'rtsp://192.168.1.20:554/stream2');
  });

  test('keeps a plain address as it is', () {
    expect(cleanStreamUrl('rtsp://user:pass@192.168.1.20:554/stream1'), 'rtsp://user:pass@192.168.1.20:554/stream1');
  });

  test('encodes special characters in the password', () {
    final url = cleanStreamUrl('rtsp://admin:a%zz#b?c@d/e@192.168.1.20:554/stream1')!;
    final uri = Uri.parse(url);
    expect(uri.host, '192.168.1.20');
    expect(uri.port, 554);
    expect(uri.path, '/stream1');
    expect(Uri.decodeComponent(uri.userInfo.split(':')[1]), 'a%zz#b?c@d/e');
  });

  test('is safe to run twice', () {
    final once = cleanStreamUrl('admin:p@ss w#rd@cam.local/live')!;
    expect(cleanStreamUrl(once), once);
    expect(Uri.decodeComponent(Uri.parse(once).userInfo.split(':')[1]), 'p@ss w#rd');
  });

  test('keeps an IPv6 host', () {
    final uri = Uri.parse(cleanStreamUrl('rtsp://u:p@[fe80::1]:8554/live')!);
    expect(uri.host, 'fe80::1');
    expect(uri.port, 8554);
  });

  test('rejects addresses that cannot be used', () {
    expect(cleanStreamUrl(''), isNull);
    expect(cleanStreamUrl('rtsp://'), isNull);
    expect(cleanStreamUrl('rtsp://user:pass@'), isNull);
    expect(cleanStreamUrl('1http://host'), isNull);
  });
}
