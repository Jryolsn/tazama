import 'dart:async';

import 'package:flauncher/media_panel/stream_url.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Plays a network stream (RTSP, HLS, ...) filling its box. Muted unless [sound] is set.
class StreamView extends StatefulWidget {
  final String url;
  final bool sound;
  final BoxFit fit;

  const StreamView({super.key, required this.url, this.sound = false, this.fit = BoxFit.cover});

  @override
  State<StreamView> createState() => _StreamViewState();
}

class _StreamViewState extends State<StreamView> {
  static final _options = VideoPlayerOptions(mixWithOthers: true);
  VideoPlayerController? _video;
  bool _failed = false;

  /// Bumped on every start and stop so a start that finishes late throws its player away.
  int _generation = 0;
  int _attempt = 0;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(StreamView old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _stop();
      _attempt = 0;
      _start();
    }
  }

  Future<void> _start() async {
    _retry?.cancel();
    final gen = ++_generation;
    final address = cleanStreamUrl(widget.url);
    final uri = address == null ? null : Uri.tryParse(address);
    if (uri == null) {
      // Only reached from initState/didUpdateWidget, where a build follows anyway.
      _failed = true;
      return;
    }
    final controller = VideoPlayerController.networkUrl(uri, videoPlayerOptions: _options);
    try {
      await controller.initialize();
      await controller.setVolume(widget.sound ? 1 : 0);
      await controller.play();
    } catch (_) {
      await controller.dispose();
      if (mounted && gen == _generation) _onLost();
      return;
    }
    if (!mounted || gen != _generation) {
      await controller.dispose();
      return;
    }
    controller.addListener(() {
      if (controller.value.hasError && identical(_video, controller)) _onLost();
    });
    _attempt = 0;
    setState(() {
      _failed = false;
      _video = controller;
    });
  }

  /// The stream failed or dropped: show it, then try again after a growing pause.
  void _onLost() {
    _stop();
    setState(() => _failed = true);
    _retry = Timer(streamRetryDelay(_attempt++), () {
      if (mounted) _start();
    });
  }

  void _stop() {
    _generation++;
    _retry?.cancel();
    _video?.dispose();
    _video = null;
    _failed = false;
  }

  @override
  void dispose() {
    _generation++;
    _retry?.cancel();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final playing = video != null && video.value.isInitialized && !video.value.hasError;
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: Colors.black26),
      if (playing)
        FittedBox(
          fit: widget.fit,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: video.value.size.width, height: video.value.size.height, child: VideoPlayer(video)),
        )
      else if (_failed)
        const Center(child: Icon(Icons.videocam_off_rounded))
      else
        const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      if (playing) const LiveBadge(),
    ]);
  }
}

/// Wait before retry number [attempt] (from 0) of a dropped stream: 5, 10, 30, then 60 s.
Duration streamRetryDelay(int attempt) => const [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 30),
      Duration(seconds: 60),
    ][attempt.clamp(0, 3)];

/// The red "LIVE" mark in the top left corner.
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key});

  @override
  Widget build(BuildContext context) => Positioned(
        left: 8,
        top: 8,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(6)),
          child: const Text('LIVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
        ),
      );
}

/// Tells the user a typed stream address was not saved.
Future<void> showBadStreamUrl(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Address not saved'),
        content: const Text('That stream address is not valid. Check the address, e.g. '
            'rtsp://user:password@192.168.1.20:554/stream2'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
        ],
      ),
    );

/// Shows [child] over the whole screen; Back closes it.
Future<void> openFullscreen(BuildContext context, Widget child) => Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 150),
      reverseTransitionDuration: const Duration(milliseconds: 100),
      pageBuilder: (_, __, ___) => ColoredBox(
        color: Colors.black,
        child: Focus(autofocus: true, child: SizedBox.expand(child: child)),
      ),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(opacity: animation, child: child),
    ));
