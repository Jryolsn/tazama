/*
 * Tazama quick settings: a trimmed settings panel that opens on top of whatever app is playing
 * (hold Back or the YouTube button; hold Home for the media panel), built from the same widgets as Tazama's own settings.
 *
 * It runs in its own Flutter engine inside QuickPanelActivity, a see-through activity, so it sits under
 * Tazama's dim layer and is dimmed along with the picture.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:async';

import 'package:flauncher/actions.dart';
import 'package:flauncher/flauncher_app.dart';
import 'package:flauncher/providers/app_lock_service.dart';
import 'package:flauncher/providers/brightness_service.dart';
import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/home_assistant/notices.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/providers/vpn_guard_service.dart';
import 'package:flauncher/media_panel/media_panel.dart';
import 'package:flauncher/media_panel/media_panel_service.dart';
import 'package:flauncher/widgets/rounded_switch_list_tile.dart';
import 'package:flauncher/widgets/settings/applications_panel_page.dart';
import 'package:flauncher/widgets/settings/brightness_settings_page.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/side_panel_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flauncher/channels.dart';

const _panelChannel = MethodChannel(quickPanelChannelName);

/// Goes up by one each time the panel is shown, so it starts fresh (focus on the first row, current values).
final _shown = ValueNotifier<int>(0);

/// Which panel is up: 'quick' (hold Back), 'ha' (hold Home, the media panel), or null once closed so timers stop.
final _mode = ValueNotifier<String?>(null);

/// Bumped on every shown/hidden, so a reload that finishes after the panel closed changes nothing.
int _openGen = 0;

/// Lets a close drop full screen cameras and the dashboard pushed over the panel.
final _navigatorKey = GlobalKey<NavigatorState>();

void _popToPanel() => _navigatorKey.currentState?.popUntil((route) => route.isFirst);

/// Shows the media panel at once; settings are re-read in the background and the UI follows.
void _openMediaPanel(HomeAssistantService homeAssistant, MediaPanelService mediaPanel) {
  _mode.value = 'ha';
  _shown.value++;
  unawaited(Future.wait([homeAssistant.reloadForPanel(), mediaPanel.reload()]).catchError((_) => const <void>[]));
}

/// The app the panel was opened over, and the VPN status (from the accessibility service).
final _currentApp = ValueNotifier<Map<dynamic, dynamic>?>(null);

Future<void> _loadCurrentApp() async {
  try {
    _currentApp.value = await _panelChannel.invokeMapMethod<dynamic, dynamic>('currentApp');
  } catch (e) {
    _currentApp.value = null;
  }
}

@pragma('vm:entry-point')
Future<void> quickPanelMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  // This engine stays loaded while the panel is closed, so keep its image cache small.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 24 << 20;
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsService(prefs);
  final brightness = BrightnessService(prefs);
  final lock = AppLockService();
  final homeAssistant = HomeAssistantService(prefs);
  final mediaPanel = MediaPanelService(prefs);
  final notices = HaNoticeSettings(prefs);
  HaNoticeListener(homeAssistant, notices, prefs).start();

  _panelChannel.setMethodCallHandler((call) async {
    if (call.method == 'hidden') {
      _openGen++;
      _popToPanel();
      _mode.value = null;
      PaintingBinding.instance.imageCache.clear();
      return null;
    }
    if (call.method == 'shown') {
      final gen = ++_openGen;
      // In case 'hidden' never came (another panel took over).
      _popToPanel();
      final mode = call.arguments is String ? call.arguments as String : 'quick';
      if (mode == 'ha') {
        _openMediaPanel(homeAssistant, mediaPanel);
        return null;
      }
      _mode.value = mode;
      // Tazama's settings may have changed since last time.
      await prefs.reload();
      await brightness.applyCurrentSlotBrightness();
      await lock.refresh();
      await _loadCurrentApp();
      if (gen != _openGen) return null;
      _shown.value++;
      // Right after the panel opens the VPN table can still be missing: look once more shortly after.
      final first = _currentApp.value;
      if (first != null && first['covered'] == null && (first['vpn'] as Map?)?['up'] == true) {
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (gen == _openGen) _loadCurrentApp();
        });
      }
    }
    return null;
  });

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: brightness),
      ChangeNotifierProvider.value(value: lock),
      ChangeNotifierProvider.value(value: homeAssistant),
      ChangeNotifierProvider.value(value: mediaPanel),
      ChangeNotifierProvider.value(value: notices),
    ],
    child: const _QuickPanelApp(),
  ));
  WidgetsBinding.instance.addPostFrameCallback((_) => _panelChannel.invokeMethod('ready'));
}

Future<void> _close() => _panelChannel.invokeMethod('close');

class _QuickPanelApp extends StatelessWidget {
  const _QuickPanelApp();

  static const _back = PrioritizedIntents(orderedIntents: [DismissIntent(), BackIntent()]);

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsService, Color>(
      selector: (_, settings) => settings.accentColor,
      builder: (context, accentColor, _) => MaterialApp(
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'Tazama quick settings',
        theme: arcTheme(accentColor),
        shortcuts: {
          ...WidgetsApp.defaultShortcuts,
          const SingleActivator(LogicalKeyboardKey.escape): _back,
          const SingleActivator(LogicalKeyboardKey.gameButtonB): _back,
          const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
        },
        home: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _close();
          },
          child: ValueListenableBuilder<String?>(
            valueListenable: _mode,
            builder: (context, mode, _) => ValueListenableBuilder<int>(
              valueListenable: _shown,
              builder: (context, shown, _) => switch (mode) {
                'ha' => _MediaSheet(key: ValueKey(shown)),
                'quick' => _QuickPanel(key: ValueKey(shown)),
                _ => const SizedBox.shrink(),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickPanel extends StatelessWidget {
  const _QuickPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final textStyle = Theme.of(context).textTheme.bodyMedium;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // A light scrim next to the panel; the app keeps showing behind it.
          GestureDetector(
            onTap: _close,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Color(0x66000000), Color(0x00000000)],
                ),
              ),
            ),
          ),
          SidePanelDialog(
            width: SettingsStyle.panelWidth,
            isRightSide: false,
            child: Actions(
              actions: {BackIntent: CallbackAction<BackIntent>(onInvoke: (_) => _close())},
              child: Column(
                children: [
                  const SettingsPageHeader(title: 'Quick panel'),
                  // Fixed above the list, so the open app is always in view.
                  const _CurrentAppHeader(),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (i, id) in settings.quickPanelOrder
                              .where((id) => !settings.quickPanelHidden.contains(id))
                              .indexed)
                            ..._item(context, id, first: i == 0),
                          FocusableSettingsTile(
                            leading: const Icon(Icons.settings_outlined),
                            // Fallback focus when no shortcut above can take it.
                            autofocus: true,
                            title: Text('All settings', style: textStyle),
                            showChevron: true,
                            onPressed: () => _panelChannel.invokeMethod('openLauncherSettings'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One shortcut chosen in Settings > Quick panel; empty when it does not apply right now.
  List<Widget> _item(BuildContext context, String id, {required bool first}) {
    final brightness = context.watch<BrightnessService>();
    final lock = context.watch<AppLockService>();
    final textStyle = Theme.of(context).textTheme.bodyMedium;
    switch (id) {
      case 'dim':
        return [
          RoundedSwitchListTile(
            autofocus: first,
            title: Text('Dim screen', style: textStyle),
            secondary: Icon(brightness.isDimNow ? Icons.nightlight : Icons.nightlight_outlined),
            value: brightness.isDimNow,
            onChanged: (value) => brightness.setDimNow(value),
          ),
          BrightnessSlider(
            label: 'Screen brightness',
            icon: Icons.nightlight,
            isCurrentSlot: brightness.isDimNow,
            brightness: brightness.dimNowBrightness,
            onChanged: (value) async {
              // Moving the slider means "dim now", as in the old panel.
              await brightness.setDimNowBrightness(value);
              if (!brightness.isDimNow) await brightness.setDimNow(true);
            },
          ),
          const SettingsSectionDivider(),
        ];
      case 'vpn':
        return [_VpnSection(autofocus: first)];
      case 'lock':
        if (!lock.hasPin) return const [];
        return [
          FocusableSettingsTile(
            leading: const Icon(Icons.lock_outline),
            autofocus: first,
            title: Text('Lock apps now', style: textStyle),
            onPressed: () => _panelChannel.invokeMethod('lockNow'),
          ),
          FocusableSettingsTile(
            leading: const Icon(Icons.timer_outlined),
            title: Text('Stay unlocked: ${lock.relockOption.label}', style: textStyle),
            onPressed: () => pickRelock(context, lock),
          ),
          const SettingsSectionDivider(),
        ];
      case 'apps':
        final open = _currentApp.value;
        final openPackage = open?['packageName'] as String?;
        return [
          if (openPackage != null)
            FocusableSettingsTile(
              leading: const Icon(Icons.close_rounded),
              autofocus: first,
              title: Text('Close ${open!['name'] ?? openPackage}', style: textStyle, overflow: TextOverflow.ellipsis),
              onPressed: () => _panelChannel.invokeMethod('closeApp', openPackage),
            ),
          FocusableSettingsTile(
            leading: const Icon(Icons.layers_outlined),
            autofocus: first && openPackage == null,
            title: Text('Recent apps', style: textStyle),
            onPressed: () => _panelChannel.invokeMethod('openRecentApps'),
          ),
          const SettingsSectionDivider(),
        ];
      case 'camera':
        return [
          FocusableSettingsTile(
            leading: const Icon(Icons.videocam_outlined),
            autofocus: first,
            title: Text('Tazama Link', style: textStyle),
            onPressed: () => _panelChannel.invokeMethod('openPhoneCamera'),
          ),
        ];
      case 'mediaPanel':
        return [
          FocusableSettingsTile(
            leading: const Icon(Icons.view_sidebar_outlined),
            autofocus: first,
            title: Text('Media panel', style: textStyle),
            onPressed: () =>
                _openMediaPanel(context.read<HomeAssistantService>(), context.read<MediaPanelService>()),
          ),
        ];
    }
    return const [];
  }
}

/// The media panel; by default on the right so it is easy to tell from quick settings.
class _MediaSheet extends StatelessWidget {
  const _MediaSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final panel = context.watch<MediaPanelService>();
    final right = panel.panelOnRight;
    return Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            GestureDetector(
              onTap: _close,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: right ? Alignment.centerRight : Alignment.centerLeft,
                    end: right ? Alignment.centerLeft : Alignment.centerRight,
                    colors: const [Color(0x66000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
            SidePanelDialog(
              width: SettingsStyle.panelWidth * (panel.panelWide ? 1.6 : 1),
              isRightSide: right,
              child: Actions(
                actions: {BackIntent: CallbackAction<BackIntent>(onInvoke: (_) => _close())},
                child: MediaPanel(
                  onOpenSettings: () => _panelChannel.invokeMethod('openMediaPanelSettings'),
                ),
              ),
            ),
          ],
        ),
      );
  }
}

/// The app the panel was opened over: always in view above the list.
class _CurrentAppHeader extends StatelessWidget {
  const _CurrentAppHeader();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<dynamic, dynamic>?>(
      valueListenable: _currentApp,
      builder: (context, app, _) {
        final packageName = app?['packageName'] as String?;
        if (packageName == null) return const SizedBox.shrink();
        final name = app!['name'] as String? ?? packageName;
        final icon = app['icon'];
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            if (icon is Uint8List)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(icon, width: 44, height: 44),
              )
            else
              const Icon(Icons.apps, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Now open', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54)),
                  Text(name,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Whether the open app's traffic goes through the VPN, and a switch to require VPN for it. Part of the list.
class _VpnSection extends StatelessWidget {
  final bool autofocus;

  const _VpnSection({this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<dynamic, dynamic>?>(
      valueListenable: _currentApp,
      builder: (context, app, _) {
        if (app == null) return const SizedBox.shrink();
        final vpn = VpnStatus.fromMap((app['vpn'] as Map?) ?? const {});
        final packageName = app['packageName'] as String?;
        final guarded = app['guarded'] == true;
        final textTheme = Theme.of(context).textTheme;

        final place = [vpn.flag, vpn.city ?? vpn.country].whereType<String>().join(' ');
        // covered: true/false when Tazama can see the VPN's app list, null when it can't.
        final covered = app['covered'] as bool?;
        final onVpn = vpn.up && covered != false;
        final String vpnLine;
        if (!vpn.up) {
          vpnLine = 'No VPN · direct connection';
        } else if (covered == false) {
          vpnLine = 'Not on VPN · direct connection';
        } else {
          vpnLine = [
            covered == null ? 'VPN on (this app not checked)' : 'Through VPN',
            if (place.isNotEmpty) place,
            if (vpn.ip != null) vpn.ip!,
          ].join(' · ');
        }
        final Color color = onVpn
            ? (covered == null ? Colors.white70 : Colors.lightGreenAccent)
            : (guarded ? Colors.orangeAccent : Colors.white60);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Row(children: [
                Icon(onVpn ? Icons.lock : Icons.lock_open, size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(vpnLine, style: textTheme.bodyMedium?.copyWith(color: color))),
              ]),
            ),
            if (onVpn && vpn.vpnApp != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(34, 0, 8, 4),
                child: Text([vpn.vpnApp!, if (vpn.org != null) vpn.org!].join(' · '),
                    style: textTheme.bodySmall?.copyWith(color: Colors.white60)),
              ),
            if (packageName != null)
              RoundedSwitchListTile(
                autofocus: autofocus,
                title: Text('Require VPN for this app', style: textTheme.bodyMedium),
                secondary: Icon(guarded ? Icons.vpn_lock : Icons.vpn_key_outlined),
                value: guarded,
                onChanged: (value) async {
                  await _panelChannel.invokeMethod('setVpnGuarded', {'packageName': packageName, 'guarded': value});
                  await _loadCurrentApp();
                },
              ),
            const SettingsSectionDivider(),
          ],
        );
      },
    );
  }
}
