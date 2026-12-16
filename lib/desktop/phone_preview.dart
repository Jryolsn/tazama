import 'dart:async';

import 'package:flauncher/nebula_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Live picture of a phone's screen cast, decoded natively into a texture (PhonePreview.java).
/// Only one runs at a time; it stops when this widget goes away.
class PhonePreview extends StatefulWidget {
  const PhonePreview({super.key});

  @override
  State<PhonePreview> createState() => _PhonePreviewState();
}

class _PhonePreviewState extends State<PhonePreview> {
  static const _channel = MethodChannel('com.jryolsn.tazama/phone_preview');
  static const _events = EventChannel('com.jryolsn.tazama/phone_preview_events');

  int? _textureId;
  String _state = 'off';
  double _aspect = 16 / 9;
  StreamSubscription? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = _events.receiveBroadcastStream().listen((event) {
      if (event is! Map || !mounted) return;
      final w = event['width'], h = event['height'];
      setState(() {
        _state = event['state'] is String ? event['state'] as String : 'off';
        if (w is int && h is int && w > 0 && h > 0) _aspect = w / h;
      });
    }, onError: (e) => debugPrint('Phone preview: $e'));
    _start();
  }

  Future<void> _start() async {
    try {
      final id = await _channel.invokeMethod<int>('start');
      if (mounted) {
        setState(() => _textureId = id);
      } else {
        await _channel.invokeMethod('stop');
      }
    } catch (e) {
      debugPrint('Phone preview: $e');
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _channel.invokeMethod('stop').catchError((e) => debugPrint('Phone preview: $e'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _textureId;
    final playing = _state == 'playing' && id != null;
    return ColoredBox(
      color: Colors.black,
      child: playing
          ? Center(child: AspectRatio(aspectRatio: _aspect, child: Texture(textureId: id)))
          : Center(
              child: Text(
                _state == 'paused' ? 'Paused on the phone' : 'Connecting to the phone…',
                style: const TextStyle(fontSize: 13, color: Nebula.textMuted),
              ),
            ),
    );
  }
}
