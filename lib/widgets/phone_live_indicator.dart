import 'package:flauncher/providers/phone_live_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Status bar note while a paired phone casts its screen or shows its camera; selecting it opens Phone camera.
class PhoneLiveIndicator extends StatelessWidget {
  const PhoneLiveIndicator({super.key});

  static const _shadows = [Shadow(color: Colors.black54, offset: Offset(0, 2), blurRadius: 8)];

  @override
  Widget build(BuildContext context) {
    final live = context.watch<PhoneLiveService>();
    if (!live.live) return const SizedBox.shrink();
    final screen = live.source == 'screen';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(screen ? Icons.cast_connected : Icons.videocam,
          size: 18, color: Colors.lightBlueAccent, shadows: _shadows),
      const SizedBox(width: 6),
      Text(screen ? 'Phone casting' : 'Phone camera',
          style: const TextStyle(fontSize: 15, color: Colors.white, shadows: _shadows)),
    ]);
  }
}
