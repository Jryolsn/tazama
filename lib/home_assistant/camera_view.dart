import 'dart:async';

import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/media_panel/stream_url.dart';
import 'package:flauncher/media_panel/stream_view.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

/// A camera picture: live video when [live] is set, otherwise refreshed snapshots. A direct
/// RTSP address set for the camera is played first (low delay, with sound); HA's HLS stream is the fallback.
class HaCameraView extends StatefulWidget {
  final String entityId;
  final bool live;
  final bool sound;

  const HaCameraView({super.key, required this.entityId, this.live = false, this.sound = false});

  @override
  State<HaCameraView> createState() => _HaCameraViewState();
}

class _HaCameraViewState extends State<HaCameraView> {
  static final _options = VideoPlayerOptions(mixWithOthers: true);
  VideoPlayerController? _video;
  Timer? _snapshotTimer;
  Duration? _snapshotPeriod;
  int _snapshot = 0;
  bool _streamFailed = false;

  /// Bumped on every start and stop so a start that finishes late throws its player away.
  int _generation = 0;
  int _attempt = 0;
  Timer? _retry;

  /// The last snapshot shown, dropped from the image cache once the next one is up.
  ImageProvider? _shownImage;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    if (widget.live) unawaited(_startStream());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _syncSnapshotTimer();
  }

  @override
  void didUpdateWidget(HaCameraView old) {
    super.didUpdateWidget(old);
    if (old.live != widget.live) {
      _attempt = 0;
      if (widget.live) {
        unawaited(_startStream());
      } else {
        _stopStream();
      }
    }
    _syncSnapshotTimer();
  }

  /// (Re)starts the snapshot timer when its period changed (live mode or the refresh setting).
  void _syncSnapshotTimer() {
    final ha = context.read<HomeAssistantService>();
    final period = Duration(seconds: widget.live ? 2 : ha.cameraRefreshSeconds);
    if (period == _snapshotPeriod && _snapshotTimer != null) return;
    _snapshotPeriod = period;
    _snapshotTimer?.cancel();
    _snapshotTimer = Timer.periodic(period, (_) {
      if (!mounted || _route?.isCurrent == false) return;
      if (!_streamPlaying) setState(() => _snapshot++);
    });
  }

  bool get _streamPlaying {
    final video = _video;
    return video != null && video.value.isInitialized && !video.value.hasError;
  }

  bool _wanted(int gen) => mounted && widget.live && gen == _generation;

  Future<void> _startStream() async {
    _retry?.cancel();
    final gen = ++_generation;
    try {
      final ha = context.read<HomeAssistantService>();
      final rtsp = ha.rtspUrlOf(widget.entityId);
      final clean = rtsp == null ? null : cleanStreamUrl(rtsp);
      final rtspUri = clean == null ? null : Uri.tryParse(clean);
      if (rtspUri != null &&
          await _play(gen, VideoPlayerController.networkUrl(rtspUri, videoPlayerOptions: _options))) {
        return;
      }
      if (!_wanted(gen)) return;
      final url = await ha.fetchHlsUrl(widget.entityId);
      if (!_wanted(gen)) return;
      if (url != null &&
          await _play(gen,
              VideoPlayerController.networkUrl(url, httpHeaders: ha.authHeaders, videoPlayerOptions: _options))) {
        return;
      }
    } catch (_) {
      // Falls through to the failed state below.
    }
    if (_wanted(gen)) _onLost();
  }

  /// Starts [controller]; true once it plays (or the view no longer wants it).
  Future<bool> _play(int gen, VideoPlayerController controller) async {
    try {
      await controller.initialize();
      await controller.setVolume(widget.sound ? 1 : 0);
      await controller.play();
    } catch (_) {
      await controller.dispose();
      return false;
    }
    if (!_wanted(gen)) {
      await controller.dispose();
      return true;
    }
    controller.addListener(() {
      if (controller.value.hasError && identical(_video, controller)) _onLost();
    });
    final previous = _video;
    _attempt = 0;
    setState(() {
      _video = controller;
      _streamFailed = false;
    });
    await previous?.dispose();
    return true;
  }

  /// The stream failed or dropped: back to snapshots, and try again after a growing pause.
  void _onLost() {
    _stopStream();
    if (!mounted) return;
    setState(() => _streamFailed = true);
    _retry = Timer(streamRetryDelay(_attempt++), () {
      if (mounted && widget.live) unawaited(_startStream());
    });
  }

  void _stopStream() {
    _generation++;
    _retry?.cancel();
    final video = _video;
    _video = null;
    video?.dispose();
    if (mounted) setState(() => _streamFailed = false);
  }

  @override
  void dispose() {
    _generation++;
    _retry?.cancel();
    _snapshotTimer?.cancel();
    _video?.dispose();
    final shown = _shownImage;
    if (shown != null) unawaited(shown.evict());
    super.dispose();
  }

  ImageProvider _snapshotImage(HomeAssistantService ha, BoxConstraints constraints) {
    final width = constraints.maxWidth.isFinite
        ? (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context)).round()
        : null;
    // Decoded at the size it is shown, not the camera's full resolution.
    final image = ResizeImage.resizeIfNeeded(
      width == null || width <= 0 ? null : width,
      null,
      NetworkImage(ha.cameraSnapshotUri(widget.entityId, _snapshot).toString(), headers: ha.authHeaders),
    );
    final previous = _shownImage;
    if (previous != null && previous != image) {
      // Every snapshot has its own URL; without this each one stays in the cache. The picture on
      // screen is kept by the Image widget (gaplessPlayback) until the new one is decoded.
      unawaited(previous.evict());
    }
    _shownImage = image;
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final video = _video;
    final playing = _streamPlaying;
    return Stack(fit: StackFit.expand, children: [
      LayoutBuilder(
        builder: (context, constraints) => Image(
          image: _snapshotImage(ha, constraints),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) =>
              const ColoredBox(color: Colors.black26, child: Center(child: Icon(Icons.videocam_off_rounded))),
        ),
      ),
      if (playing)
        FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: video!.value.size.width, height: video.value.size.height, child: VideoPlayer(video)),
        ),
      if (widget.live && video == null && !_streamFailed)
        const Positioned(right: 8, top: 8, child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
      if (widget.live && playing) const LiveBadge(),
    ]);
  }
}
