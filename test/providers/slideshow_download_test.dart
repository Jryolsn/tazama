import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flauncher/providers/slideshow_download.dart';
import 'package:flauncher/providers/unsplash_slideshow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('slideshow_download_test'));
  tearDown(() async => dir.delete(recursive: true));

  test("downloads into the target through a temp file", () async {
    final client = MockClient((_) async => http.Response.bytes([1, 2, 3], 200));
    final file = await downloadSlideshowImage(client, Uri.parse("https://x.test/a.jpg"), File("${dir.path}/a.jpg"));
    expect(file, isNotNull);
    expect(await file!.readAsBytes(), [1, 2, 3]);
    expect(dir.listSync().map((e) => e.uri.pathSegments.last), ["a.jpg"]);
  });

  test("returns null and leaves nothing behind when the image is too large", () async {
    final client = MockClient((_) async => http.Response.bytes(List.filled(2000, 7), 200));
    final file = await downloadSlideshowImage(client, Uri.parse("https://x.test/a.jpg"), File("${dir.path}/a.jpg"),
        maxBytes: 1000);
    expect(file, isNull);
    expect(dir.listSync(), isEmpty);
  });

  test("returns null when the server never answers", () async {
    final client = MockClient((_) => Completer<http.Response>().future);
    final file = await downloadSlideshowImage(client, Uri.parse("https://x.test/a.jpg"), File("${dir.path}/a.jpg"),
        timeout: const Duration(milliseconds: 100));
    expect(file, isNull);
  });

  test("returns null on a stalled stream and removes the temp file", () async {
    final client = MockClient.streaming((_, __) async {
      final body = StreamController<List<int>>();
      body.add([1, 2, 3]); // then nothing more
      return http.StreamedResponse(body.stream, 200);
    });
    final file = await downloadSlideshowImage(client, Uri.parse("https://x.test/a.jpg"), File("${dir.path}/a.jpg"),
        timeout: const Duration(milliseconds: 200));
    expect(file, isNull);
    expect(dir.listSync(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test("Unsplash next gives up after the request timeout", () {
    fakeAsync((async) {
      var calls = 0;
      final client = MockClient((_) {
        calls++;
        return Completer<http.Response>().future;
      });
      var done = false;
      (File, String)? result;
      UnsplashSlideshow(dir, client: client).next({'topics': 't'}, "key").then((r) {
        result = r;
        done = true;
      });
      async.elapse(slideshowRequestTimeout - const Duration(seconds: 1));
      expect(done, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(done, isTrue);
      expect(result, isNull);
      expect(calls, 1);
    });
  });
}
