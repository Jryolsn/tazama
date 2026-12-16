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
  static const _previewEvents = EventChannel('com.jryolsn.tazama/phone_preview_events');

  StreamSubscription? _subscription;
  StreamSubscription? _previewSubscription;
  String _source = '';
  String _phone = '';
  String _previewState = 'off';
  double _previewAspect = 16 / 9;

  /// 'screen', 'camera' or '' when no paired phone is live.
  String get source => _source;
  String get phone => _phone;
  bool get live => _source.isNotEmpty;

  /// State of the home screen's small picture (PhonePreview.java): off, waiting, connecting, playing, paused.
  String get previewState => _previewState;

  /// Width / height of the cast picture.
  double get previewAspect => _previewAspect;

  /// The Phone widget only shows while a phone casts and its picture is playing.
  bool get screenVisible => _source == 'screen' && _previewState == 'playing';

  PhoneLiveService({Stream<dynamic>? events, Stream<dynamic>? previewEvents}) {
    _subscription = (events ?? _events.receiveBroadcastStream()).listen((event) {
      if (event is Map) update(event);
    }, onError: (e) => debugPrint('Phone live: $e'));
    _previewSubscription = (previewEvents ?? _previewEvents.receiveBroadcastStream()).listen((event) {
      if (event is Map) updatePreview(event);
    }, onError: (e) => debugPrint('Phone preview: $e'));
  }

  @visibleForTesting
  void updatePreview(Map<dynamic, dynamic> event) {
    final state = event['state'] is String ? event['state'] as String : 'off';
    final w = event['width'], h = event['height'];
    final aspect = w is int && h is int && w > 0 && h > 0 ? w / h : _previewAspect;
    if (state == _previewState && aspect == _previewAspect) return;
    _previewState = state;
    _previewAspect = aspect;
    notifyListeners();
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
    _previewSubscription?.cancel();
    super.dispose();
  }
}
