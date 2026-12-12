import 'dart:convert';

import 'package:flauncher/home_assistant/camera_view.dart';
import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_video_player.dart';

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions,
          WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async =>
      values[key];
}

void main() {
  late FakeVideoPlayer player;
  late HomeAssistantService ha;

  setUp(() async {
    player = FakeVideoPlayer.install();
    SharedPreferences.setMockInitialValues({});
    final secure = _MemorySecureStorage()
      ..values['home_assistant_rtsp'] = jsonEncode({'camera.door': 'rtsp://u:p@cam/live'});
    ha = HomeAssistantService(await SharedPreferences.getInstance(), secureStorage: secure);
    await ha.refreshConfig();
  });

  Future<void> pumpView(WidgetTester tester, {required bool live}) => tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider.value(
          value: ha,
          child: SizedBox(width: 320, height: 180, child: HaCameraView(entityId: 'camera.door', live: live)),
        ),
      ));

  testWidgets('toggling live quickly leaves at most one player', (tester) async {
    player.autoStart = false;
    await pumpView(tester, live: true);
    await settle(tester);
    await pumpView(tester, live: false);
    await pumpView(tester, live: true);
    await settle(tester);
    await pumpView(tester, live: false);
    await pumpView(tester, live: true);
    await settle(tester);
    expect(player.created.length, 3);

    for (final id in [...player.created]) {
      player.start(id);
    }
    await settle(tester);
    await settle(tester);
    expect(player.alive.length, 1);
    expect(find.text('LIVE'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(player.alive, isEmpty);
  });

  testWidgets('a dropped stream hides LIVE and starts again', (tester) async {
    await pumpView(tester, live: true);
    await settle(tester);
    await settle(tester);
    expect(find.text('LIVE'), findsOneWidget);

    player.fail(player.created.single);
    await settle(tester);
    expect(find.text('LIVE'), findsNothing);
    expect(player.alive, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await settle(tester);
    await settle(tester);
    expect(player.created.length, 2);
    expect(find.text('LIVE'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}
