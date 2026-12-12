import 'dart:async';

import 'package:flauncher/desktop/desktop.dart';
import 'package:flauncher/desktop/desktop_service.dart';
import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/media_panel/media_panel_service.dart';
import 'package:flauncher/gradients.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks.mocks.dart';

String? _focused() => FocusManager.instance.primaryFocus?.debugLabel;

/// Configured Home Assistant whose answers the test controls.
class _FakeHa extends HomeAssistantService {
  _FakeHa(super.prefs);

  int calls = 0;
  int running = 0;
  int maxRunning = 0;
  Future<HaSnapshot?> Function() answer = () async => HaSnapshot({}, {});

  @override
  bool get isConfigured => true;

  @override
  Future<HaSnapshot?> fetchStatesOf(Iterable<String> ids) async {
    calls++;
    running++;
    if (running > maxRunning) maxRunning = running;
    try {
      return await answer();
    } finally {
      running--;
    }
  }
}

void main() {
  late DesktopService desktop;

  Future<void> pump(WidgetTester tester,
      {Map<String, Object> prefsExtra = const {},
      HomeAssistantService Function(SharedPreferences)? ha,
      WallpaperService? wallpaper}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'desktop_pages': '[[{"id":"clock","type":"clock","w":2,"h":2,"x":0,"y":0},'
          '{"id":"ha","type":"homeAssistant","w":1,"h":1,"ref":"light.x","x":3,"y":1}],'
          '[{"id":"clock2","type":"clock","w":4,"h":1,"x":0,"y":0}]]',
      ...prefsExtra,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    desktop = DesktopService(prefs);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: desktop),
        ChangeNotifierProvider(create: (_) => SettingsService(prefs)),
        ChangeNotifierProvider<HomeAssistantService>(create: (_) => ha?.call(prefs) ?? HomeAssistantService(prefs)),
        if (wallpaper != null) ChangeNotifierProvider<WallpaperService>.value(value: wallpaper),
        ChangeNotifierProvider(create: (_) => MediaPanelService(prefs)),
      ],
      child: const MaterialApp(home: Scaffold(body: Desktop())),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('the clock takes no focus and the pencil turns pages', (tester) async {
    await pump(tester);
    expect(desktop.pages[0].first.type, DesktopWidgetType.clock);
    final state = tester.state<DesktopState>(find.byType(Desktop));
    expect(state.focusFromBelow(const Rect.fromLTWH(0, 500, 200, 40)), isTrue);
    await tester.pumpAndSettle();
    expect(_focused(), 'desktop:ha');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'desktop:ha');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(), 'desktop:_pencil');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'desktop:_pencil');
    expect(find.byKey(const ValueKey('clock2')), findsOneWidget);
  });

  testWidgets('edit mode offers new pages on both sides and Home returns to the home page', (tester) async {
    await pump(tester);
    tester.state<DesktopState>(find.byType(Desktop)).focusFromBelow(const Rect.fromLTWH(0, 500, 200, 40));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Done'), findsOneWidget);
    expect(_focused(), 'desktop:clock');

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'desktop:_new_page');
    await press(tester, LogicalKeyboardKey.select);
    expect(desktop.pages.length, 3);
    expect(desktop.homePage, 1);
    expect(_focused(), 'desktop:_cell:0:0');

    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Done'), findsNothing);
    expect(_focused(), 'desktop:_pencil');

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.jryolsn.tazama/home', const StandardMethodCodec().encodeMethodCall(const MethodCall('home')), (_) {});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ha')), findsOneWidget);
  });

  testWidgets('Blur style uses the cached wallpaper blur, not a live BackdropFilter', (tester) async {
    final wallpaper = MockWallpaperService();
    when(wallpaper.gradient).thenReturn(FLauncherGradients.greatWhale);
    when(wallpaper.wallpaper).thenReturn(null);
    when(wallpaper.wallpaperVideoFile).thenReturn(null);
    when(wallpaper.wallpaperRevision).thenReturn(0);
    await pump(tester, prefsExtra: {'desktop_widget_background': 'blur'}, wallpaper: wallpaper);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('Home Assistant polling never overlaps and backs off while the server is down', (tester) async {
    late _FakeHa ha;
    await pump(tester, ha: (prefs) => ha = _FakeHa(prefs));
    await tester.pump();
    final first = ha.calls;
    expect(first, greaterThan(0));

    // A slow server: ticks every 5 s must not start a second request while one is out.
    final slow = Completer<HaSnapshot?>();
    ha.answer = () => slow.future;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(ha.maxRunning, 1);
    expect(ha.calls, first + 1);
    slow.complete(null);
    await tester.pump();

    // Down: the next try waits 15 s, not 5.
    ha.answer = () async => null;
    final before = ha.calls;
    await tester.pump(const Duration(seconds: 10));
    expect(ha.calls, before);
    await tester.pump(const Duration(seconds: 10));
    expect(ha.calls, before + 1);
    await tester.pump(const Duration(seconds: 20));
    expect(ha.calls, before + 1); // now 30 s
    await tester.pump(const Duration(seconds: 15));
    expect(ha.calls, before + 2);
  });
}
