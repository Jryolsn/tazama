import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A video player platform whose players start only when the test says so.
class FakeVideoPlayer extends VideoPlayerPlatform with MockPlatformInterfaceMixin {
  final created = <int>[];
  final disposed = <int>[];
  final _events = <int, StreamController<VideoEvent>>{};
  int _next = 0;

  /// Players start as soon as they are created unless this is false.
  bool autoStart = true;

  static FakeVideoPlayer install() {
    final fake = FakeVideoPlayer();
    VideoPlayerPlatform.instance = fake;
    return fake;
  }

  List<int> get alive => created.where((id) => !disposed.contains(id)).toList();

  void start(int id) => _events[id]!.add(VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(640, 360),
        duration: const Duration(hours: 1),
      ));

  void fail(int id) => _events[id]!.addError(PlatformException(code: 'error', message: 'Stream lost'));

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    created.add(id);
    _events[id] = StreamController<VideoEvent>();
    if (autoStart) scheduleMicrotask(() => start(id));
    return id;
  }

  @override
  Future<int?> create(DataSource dataSource) => createWithOptions(VideoCreationOptions(
        dataSource: dataSource,
        viewType: VideoViewType.textureView,
      ));

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    unawaited(_events[playerId]?.close());
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();
}

/// Lets the players' async start/stop steps run; their events arrive outside the fake clock.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}
