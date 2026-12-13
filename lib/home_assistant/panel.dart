import 'dart:async';

import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/home_assistant/camera_view.dart';
import 'package:flauncher/home_assistant/dashboard.dart';
import 'package:flauncher/home_assistant/media_card.dart';
import 'package:flauncher/media_panel/stream_view.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

String haDomainLabel(String domain) => switch (domain) {
      'light' => 'Lights',
      'switch' => 'Switches',
      'scene' => 'Scenes',
      'script' => 'Scripts',
      'camera' => 'Cameras',
      'cover' => 'Covers',
      'fan' => 'Fans',
      'lock' => 'Locks',
      'media_player' => 'Media players',
      'climate' => 'Climate',
      'sensor' => 'Sensors',
      'binary_sensor' => 'Binary sensors',
      'input_boolean' => 'Helpers',
      'automation' => 'Automations',
      'button' || 'input_button' => 'Buttons',
      'vacuum' => 'Vacuums',
      'siren' => 'Sirens',
      'humidifier' => 'Humidifiers',
      'water_heater' => 'Water heaters',
      'weather' => 'Weather',
      'person' => 'People',
      'device_tracker' => 'Devices',
      _ => domain,
    };

IconData haEntityIcon(HaEntity entity) => switch (entity.domain) {
      'light' => entity.isOn ? Icons.lightbulb_rounded : Icons.lightbulb_outline_rounded,
      'switch' || 'input_boolean' => entity.isOn ? Icons.toggle_on_rounded : Icons.toggle_off_rounded,
      'scene' => Icons.palette_rounded,
      'script' => Icons.play_arrow_rounded,
      'camera' => Icons.videocam_rounded,
      'cover' => Icons.blinds_rounded,
      'fan' => Icons.mode_fan_off_rounded,
      'lock' => entity.state == 'locked' ? Icons.lock_rounded : Icons.lock_open_rounded,
      'media_player' => entity.state == 'playing' ? Icons.pause_circle_rounded : Icons.play_circle_rounded,
      'climate' => Icons.thermostat_rounded,
      'automation' => Icons.smart_toy_rounded,
      'button' || 'input_button' => Icons.radio_button_checked_rounded,
      'vacuum' => Icons.cleaning_services_rounded,
      'siren' => Icons.campaign_rounded,
      'humidifier' => Icons.water_drop_rounded,
      'water_heater' => Icons.hot_tub_rounded,
      'weather' => Icons.wb_cloudy_rounded,
      'person' || 'device_tracker' => entity.state == 'home' ? Icons.person_rounded : Icons.person_outline_rounded,
      'binary_sensor' => entity.isOn ? Icons.sensors_rounded : Icons.sensors_off_rounded,
      _ => Icons.sensors_rounded,
    };

/// The Home Assistant card of the media panel: the chosen entities and the dashboard.
class HomeAssistantSection extends StatefulWidget {
  final String title;
  final bool autofocus;

  /// Called after the first load, once its rows can take focus.
  final VoidCallback? onLoaded;

  const HomeAssistantSection({super.key, required this.title, this.autofocus = false, this.onLoaded});

  @override
  State<HomeAssistantSection> createState() => _HomeAssistantSectionState();
}

class _HomeAssistantSectionState extends State<HomeAssistantSection> {
  Map<String, HaEntity> _states = {};
  Set<String> _missing = {};
  bool _loaded = false;
  bool _failed = false;
  Timer? _poll;

  // One request at a time; a refresh asked for meanwhile runs right after, so an older
  // answer can never land on top of a newer one.
  bool _inFlight = false;
  bool _dirty = false;

  String? _actionError;
  Timer? _actionErrorTimer;

  /// True while a full screen camera or the dashboard covers the panel: polling and tiles pause.
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    final ha = context.read<HomeAssistantService>();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _refresh());
    if (ha.holdHomeOpensDashboard && ha.isConfigured && ha.dashboardPath != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openDashboard(ha);
      });
    }
  }

  void _openDashboard(HomeAssistantService ha) =>
      _cover(() => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => HomeAssistantDashboard(ha: ha, path: ha.dashboardPath!),
          )));

  /// Runs [open] (a pushed route) unless something already covers the panel.
  Future<void> _cover(Future<void> Function() open) async {
    if (_covered) return;
    setState(() => _covered = true);
    try {
      await open();
    } finally {
      if (mounted) {
        setState(() => _covered = false);
        unawaited(_refresh());
      }
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _actionErrorTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_covered) return;
    if (_inFlight) {
      _dirty = true;
      return;
    }
    _inFlight = true;
    try {
      do {
        _dirty = false;
        final ha = context.read<HomeAssistantService>();
        final result = await ha.fetchStatesOf(ha.panelEntities);
        if (!mounted) return;
        if (!_loaded && widget.onLoaded != null) WidgetsBinding.instance.addPostFrameCallback((_) => widget.onLoaded!());
        setState(() {
          _loaded = true;
          _failed = result == null;
          if (result != null) {
            _states = result.entities;
            _missing = result.missing;
          }
        });
      } while (_dirty && mounted);
    } finally {
      _inFlight = false;
    }
  }

  void _showActionError() {
    _actionErrorTimer?.cancel();
    setState(() => _actionError = "Couldn't reach Home Assistant");
    _actionErrorTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _actionError = null);
    });
  }

  Future<void> _activate(HaEntity entity) async {
    final ha = context.read<HomeAssistantService>();
    if (entity.domain == 'camera') {
      _showCamera(entity);
      return;
    }
    if (await ha.runPrimaryAction(entity)) {
      await Future.delayed(const Duration(milliseconds: 300));
      await _refresh();
    } else if (mounted) {
      _showActionError();
    }
  }

  Future<void> _dim(HaEntity entity, int step) async {
    final ok = await context
        .read<HomeAssistantService>()
        .callService('light', 'turn_on', entity.entityId, {'brightness_step_pct': step});
    if (ok) {
      await _refresh();
    } else if (mounted) {
      _showActionError();
    }
  }

  void _showCamera(HaEntity entity) => _cover(() => openFullscreen(
        context,
        ChangeNotifierProvider.value(
          value: context.read<HomeAssistantService>(),
          child: Center(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: HaCameraView(entityId: entity.entityId, live: true, sound: true),
            ),
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final body = Theme.of(context).textTheme.bodyMedium;
    final small = Theme.of(context).textTheme.bodySmall;

    final children = <Widget>[SettingsGroupLabel(ha.locationName ?? widget.title)];
    if (!ha.isConfigured) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text('Connect your Home Assistant server in the launcher settings.', style: body),
      ));
    } else if (ha.panelEntities.isEmpty && ha.dashboardPath == null) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text('No controls chosen yet. Pick them in Home Assistant settings > Controls.', style: body),
      ));
    } else if (!_loaded) {
      children.add(const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())));
    } else {
      if (ha.dashboardPath != null) {
        children.add(_EntityKey(
          child: FocusableSettingsTile(
            autofocus: widget.autofocus,
            leading: const Icon(Icons.space_dashboard_rounded),
            title: Text('Open dashboard', style: body),
            showChevron: true,
            onPressed: () => _openDashboard(ha),
          ),
        ));
      }
      if (_failed) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('Home Assistant is not answering', style: const TextStyle(color: Colors.orangeAccent)),
        ));
      }
      if (_actionError != null) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(_actionError!, style: const TextStyle(color: Colors.orangeAccent)),
        ));
      }
      for (final id in ha.panelEntities) {
        final entity = _states[id];
        if (entity == null) {
          if (_missing.contains(id)) {
            children.add(Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text('$id is no longer in Home Assistant. Remove it in settings > Controls.', style: small),
            ));
          }
          continue;
        }
        final autofocus = widget.autofocus && children.whereType<_EntityKey>().isEmpty;
        if (entity.domain == 'camera') {
          children.add(_EntityKey(
            child: _CameraTile(
              autofocus: autofocus,
              paused: _covered,
              entity: entity,
              name: ha.nameOf(entity),
              onPressed: () => _activate(entity),
            ),
          ));
          continue;
        }
        if (entity.domain == 'media_player') {
          children.add(_EntityKey(
            child: HaMediaCard(
              autofocus: autofocus,
              entity: entity,
              name: ha.nameOf(entity),
              onChanged: () => Future.delayed(const Duration(milliseconds: 300), _refresh),
            ),
          ));
          continue;
        }
        final actionable = HomeAssistantService.primaryAction(entity) != null;
        children.add(_EntityKey(
          child: _Dimmable(
            enabled: entity.dimmable && !entity.unavailable,
            onStep: (step) => _dim(entity, step),
            child: FocusableSettingsTile(
            autofocus: autofocus,
            leading: Icon(haEntityIcon(entity),
                color: entity.isOn ? Theme.of(context).colorScheme.primary : null),
            title: Text(ha.nameOf(entity), style: body, overflow: TextOverflow.ellipsis),
            trailing: Text(entity.unavailable ? 'unavailable' : entity.displayState, style: small),
            onPressed: actionable && !entity.unavailable ? () => _activate(entity) : _refresh,
          ),
          ),
        ));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }
}

/// Left/Right on a dimmable light changes its brightness.
class _Dimmable extends StatelessWidget {
  final bool enabled;
  final ValueChanged<int> onStep;
  final Widget child;

  const _Dimmable({required this.enabled, required this.onStep, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          onStep(10);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          onStep(-10);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}

/// Marks a row that is an entity, to know which one gets the first focus.
class _EntityKey extends StatelessWidget {
  final Widget child;

  const _EntityKey({required this.child});

  @override
  Widget build(BuildContext context) => child;
}

class _CameraTile extends StatefulWidget {
  final HaEntity entity;
  final String name;
  final bool autofocus;
  final VoidCallback onPressed;

  /// Something covers the panel (e.g. this camera in full screen): no stream in the tile.
  final bool paused;

  const _CameraTile(
      {required this.entity, required this.name, required this.autofocus, required this.onPressed, this.paused = false});

  @override
  State<_CameraTile> createState() => _CameraTileState();
}

class _CameraTileState extends State<_CameraTile> {
  bool _focused = false;
  bool _live = false;
  Timer? _liveDelay;

  void _onFocus(bool focused) {
    setState(() => _focused = focused);
    _liveDelay?.cancel();
    if (focused) {
      // In focused-only mode, wait until the focus rests so scrolling past doesn't start streams.
      _liveDelay = Timer(const Duration(milliseconds: 300), () {
        if (mounted) setState(() => _live = true);
      });
    } else {
      setState(() => _live = false);
    }
  }

  @override
  void dispose() {
    _liveDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final liveAll = context.watch<HomeAssistantService>().liveAllCameras;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Actions(
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
        child: Focus(
        autofocus: widget.autofocus,
        onFocusChange: _onFocus,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: _focused ? accent : Colors.white12, width: _focused ? 2 : 1),
                boxShadow: _focused ? [BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 16)] : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                AspectRatio(
                    aspectRatio: 16 / 9,
                    child: HaCameraView(
                        entityId: widget.entity.entityId,
                        live: !widget.paused && (_live || liveAll))),
                Positioned(
                  left: 10,
                  bottom: 8,
                  child: Text(widget.name, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
