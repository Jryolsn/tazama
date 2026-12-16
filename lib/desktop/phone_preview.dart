import 'package:flauncher/providers/phone_live_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Live picture of a phone's screen cast, decoded natively into a texture (PhonePreview.java). It waits for a
/// cast by itself, so it stays mounted while the home screen shows and draws nothing until the picture plays.
/// Only one runs at a time; it stops when this widget goes away.
class PhonePreview extends StatefulWidget {
  final bool focused;

  const PhonePreview({super.key, this.focused = false});

  @override
  State<PhonePreview> createState() => _PhonePreviewState();
}

class _PhonePreviewState extends State<PhonePreview> {
  static const _channel = MethodChannel('com.jryolsn.tazama/phone_preview');

  int? _textureId;

  @override
  void initState() {
    super.initState();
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
    _channel.invokeMethod('stop').catchError((e) => debugPrint('Phone preview: $e'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = context.watch<PhoneLiveService>();
    final id = _textureId;
    if (id == null || !phone.screenVisible) return const SizedBox.shrink();
    // Only the picture itself: no letterbox, so a portrait cast is a portrait shape.
    return Center(
      child: AspectRatio(
        aspectRatio: phone.previewAspect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: widget.focused ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2) : null,
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Texture(textureId: id)),
        ),
      ),
    );
  }
}
