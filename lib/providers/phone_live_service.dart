/*
 * Tells the home screen when a paired phone (Tazama Link) is casting its screen or showing its camera,
 * so the status bar can offer a way back to Phone camera.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:async';

import 'package:flauncher/channels.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PhoneLiveService extends ChangeNotifier {
  static const _events = EventChannel(phoneLiveEventChannelName);

  StreamSubscription? _subscription;
  String _source = '';
  String _phone = '';

  /// 'screen', 'camera' or '' when no paired phone is live.
  String get source => _source;
  String get phone => _phone;
  bool get live => _source.isNotEmpty;

  PhoneLiveService({Stream<dynamic>? events}) {
    _subscription = (events ?? _events.receiveBroadcastStream()).listen((event) {
      if (event is Map) update(event);
    }, onError: (e) => debugPrint('Phone live: $e'));
  }

  @visibleForTesting
  void update(Map<dynamic, dynamic> event) {
    final raw = event['source'];
    final source = raw == 'screen' || raw == 'camera' ? raw as String : '';
    final phone = event['phone'] is String ? event['phone'] as String : '';
    if (source == _source && phone == _phone) return;
    _source = source;
    _phone = phone;
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
