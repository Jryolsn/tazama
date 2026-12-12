import 'package:flauncher/media_panel/stream_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_video_player.dart';

void main() {
  late FakeVideoPlayer player;

  setUp(() => player = FakeVideoPlayer.install());

  Future<void> pumpView(WidgetTester tester, String url) =>
      tester.pumpWidget(MaterialApp(home: SizedBox(width: 320, height: 180, child: StreamView(url: url))));

  testWidgets('a dropped stream shows the error icon and reconnects', (tester) async {
    await pumpView(tester, 'rtsp://cam/live');
    await settle(tester);
    expect(find.text('LIVE'), findsOneWidget);

    player.fail(player.created.single);
    await settle(tester);
    expect(find.text('LIVE'), findsNothing);
    expect(find.byIcon(Icons.videocam_off_rounded), findsOneWidget);
    expect(player.alive, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await settle(tester);
    expect(player.created.length, 2);
    expect(find.text('LIVE'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(player.alive, isEmpty);
  });

  testWidgets('a stream that fails to start is retried', (tester) async {
    player.autoStart = false;
    await pumpView(tester, 'rtsp://cam/live');
    await settle(tester);
    player.fail(player.created.single);
    await settle(tester);
    expect(find.byIcon(Icons.videocam_off_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(player.created.length, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    expect(player.created.length, 2);
  });

  testWidgets('a start that finishes after the address changed is thrown away', (tester) async {
    player.autoStart = false;
    await pumpView(tester, 'rtsp://cam/one');
    await settle(tester);
    await pumpView(tester, 'rtsp://cam/two');
    await settle(tester);
    player.start(0);
    player.start(1);
    await settle(tester);
    await settle(tester);
    expect(player.alive, [1]);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(player.alive, isEmpty);
  });

  testWidgets('a broken address shows the error icon instead of spinning', (tester) async {
    await pumpView(tester, 'rtsp://user:pass@');
    expect(find.byIcon(Icons.videocam_off_rounded), findsOneWidget);
    expect(player.created, isEmpty);
  });
}
