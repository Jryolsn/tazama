import 'package:flauncher/providers/launcher_state.dart';
import 'package:flauncher/providers/phone_live_service.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/providers/vpn_guard_service.dart';
import 'package:flauncher/widgets/focus_aware_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../mocks.mocks.dart';

void main() {
  group('FocusAwareAppBar', () {
    late MockSettingsService settingsService;
    late LauncherState launcherState;
    late GlobalKey<FocusAwareAppBarState> appBarKey;

    setUp(() {
      // TV canvas: 960x540 dp at density 2.
      final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
      view.physicalSize = const Size(1920, 1080);
      view.devicePixelRatio = 2;
      settingsService = MockSettingsService();
      launcherState = LauncherState();
      appBarKey = GlobalKey<FocusAwareAppBarState>();

      when(settingsService.autoHideAppBarEnabled).thenReturn(false);
      when(settingsService.hideStatusBarInGrid).thenReturn(false);
      when(settingsService.showDateInStatusBar).thenReturn(false);
      when(settingsService.showTimeInStatusBar).thenReturn(true);
      when(settingsService.showNetworkIndicatorInStatusBar).thenReturn(false);
      when(settingsService.timeFormat).thenReturn('HH:mm');
      when(settingsService.dateFormat).thenReturn('yyyy-MM-dd');
      when(settingsService.accentColorHex).thenReturn('6750A4');
    });

    Widget createTestWidget() {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsService>.value(value: settingsService),
          ChangeNotifierProvider<LauncherState>.value(value: launcherState),
          ChangeNotifierProvider<VpnGuardService>(create: (_) => VpnGuardService()),
          ChangeNotifierProvider<PhoneLiveService>(create: (_) => PhoneLiveService(events: const Stream.empty(), previewEvents: const Stream.empty())),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: FocusAwareAppBar(key: appBarKey),
            body: const SizedBox.expand(),
          ),
        ),
      );
    }

    testWidgets('status bar is fully visible when neither autoHide nor hideInGrid is active', (tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsOneWidget);
      final container = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedContainer)),
      );
      final opacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedOpacity)),
      );
      expect(container.constraints?.maxHeight, kToolbarHeight);
      expect(opacity.opacity, 1.0);
    });

    testWidgets('remains visible in grid if hideStatusBarInGrid is false', (tester) async {
      when(settingsService.hideStatusBarInGrid).thenReturn(false);

      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      launcherState.setAppGridFocused(true);
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('focusing settings button makes status bar visible even when autoHide is true', (tester) async {
      when(settingsService.autoHideAppBarEnabled).thenReturn(true);

      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      // Initially auto-hidden
      AnimatedContainer container = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedContainer)),
      );
      AnimatedOpacity opacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedOpacity)),
      );
      IgnorePointer ignorePointer = tester.widget<IgnorePointer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(IgnorePointer)),
      );
      expect(container.constraints?.maxHeight, 0.0);
      expect(opacity.opacity, 0.0);
      expect(ignorePointer.ignoring, isTrue);

      // Focus settings
      appBarKey.currentState?.focusSettings();
      await tester.pumpAndSettle();

      container = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedContainer)),
      );
      opacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedOpacity)),
      );
      ignorePointer = tester.widget<IgnorePointer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(IgnorePointer)),
      );
      expect(container.constraints?.maxHeight, kToolbarHeight);
      expect(opacity.opacity, 1.0);
      expect(ignorePointer.ignoring, isFalse);
    });

    // hideStatusBarInGrid is no longer read by the app bar (one home layout since #24).
    testWidgets('focusing settings resets appGridFocused', (tester) async {

      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      launcherState.setAppGridFocused(true);
      await tester.pumpAndSettle();

      expect(launcherState.appGridFocused, isTrue);

      appBarKey.currentState?.focusSettings();
      await tester.pumpAndSettle();

      expect(launcherState.appGridFocused, isFalse);
      final container = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(FocusAwareAppBar), matching: find.byType(AnimatedContainer)),
      );
      expect(container.constraints?.maxHeight, kToolbarHeight);
    });
  });
}
