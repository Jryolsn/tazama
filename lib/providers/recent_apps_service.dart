/*
 * Recent apps: apps opened since the TV started, recorded by Tazama's accessibility service.
 * Closing goes through TV Settings ("Force stop"), done natively by the same service.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flauncher/channels.dart';

class RecentApp {
  final String packageName;
  final DateTime time;
  const RecentApp(this.packageName, this.time);
}

class CloseOutcome {
  final int closed;
  final int failed;

  /// False when the accessibility service is off, so nothing could be closed.
  final bool available;
  const CloseOutcome(this.closed, this.failed, {this.available = true});
}

class RecentAppsService extends ChangeNotifier with WidgetsBindingObserver {
  static const _channel = MethodChannel(mainMethodChannelName);

  List<RecentApp> _apps = const [];
  bool _closing = false;

  List<RecentApp> get apps => _apps;
  bool get closing => _closing;

  RecentAppsService() {
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    try {
      final list = await _channel.invokeListMethod<Map<dynamic, dynamic>>('recentApps') ?? const [];
      _apps = [
        for (final m in list)
          RecentApp(m['packageName'] as String, DateTime.fromMillisecondsSinceEpoch((m['time'] as num).toInt())),
      ];
      notifyListeners();
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }

  /// Drops [packageName] from the list without closing it.
  Future<void> forget(String packageName) async {
    _apps = _apps.where((a) => a.packageName != packageName).toList();
    notifyListeners();
    try {
      await _channel.invokeMethod('forgetRecentApp', packageName);
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }

  Future<CloseOutcome> close(String packageName, {bool returnHome = true}) =>
      closeAll([packageName], returnHome: returnHome);

  Future<CloseOutcome> closeAll(List<String> packages, {bool returnHome = true}) async {
    if (packages.isEmpty || _closing) return const CloseOutcome(0, 0);
    _closing = true;
    notifyListeners();
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
          'closeApps', {'packages': packages, 'returnHome': returnHome});
      if (result == null) return CloseOutcome(0, packages.length, available: false);
      return CloseOutcome((result['closed'] as num?)?.toInt() ?? 0, (result['failed'] as num?)?.toInt() ?? 0);
    } on PlatformException catch (_) {
      return CloseOutcome(0, packages.length);
    } on MissingPluginException catch (_) {
      return CloseOutcome(0, packages.length, available: false);
    } finally {
      _closing = false;
      await refresh();
    }
  }
}

/// A short line about how closing went, for a snack bar.
String closeOutcomeText(CloseOutcome outcome) {
  if (!outcome.available) return "Turn on Tazama's accessibility service to close apps";
  if (outcome.failed == 0) return outcome.closed == 1 ? 'App closed' : '${outcome.closed} apps closed';
  if (outcome.closed == 0) return outcome.failed == 1 ? "Couldn't close the app" : "Couldn't close the apps";
  return '${outcome.closed} closed, ${outcome.failed} could not be closed';
}
