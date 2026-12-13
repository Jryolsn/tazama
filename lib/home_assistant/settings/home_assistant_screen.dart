import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/home_assistant/notices.dart';
import 'package:flauncher/home_assistant/panel.dart';
import 'package:flauncher/home_assistant/settings/entities_section.dart';
import 'package:flauncher/nebula_theme.dart';
import 'package:flauncher/widgets/rounded_switch_list_tile.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/tv_text_prompt.dart';
import 'package:flauncher/media_panel/stream_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Opens the full-screen Home Assistant settings, closing the settings side panel first if asked.
void openHomeAssistantSettings(BuildContext context, {bool closeSettingsPanel = false}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (closeSettingsPanel) navigator.pop();
  navigator.push(MaterialPageRoute(builder: (_) => const HomeAssistantScreen()));
}

enum _Section { connection, controls, arrange, dashboard, cameras, notices }

/// Home Assistant settings as a full screen: a menu on the left, the chosen section on the right.
class HomeAssistantScreen extends StatefulWidget {
  const HomeAssistantScreen({super.key});

  @override
  State<HomeAssistantScreen> createState() => _HomeAssistantScreenState();
}

class _HomeAssistantScreenState extends State<HomeAssistantScreen> {
  _Section _section = _Section.connection;
  HaData? _data;
  bool _loading = false;
  // Separate scopes keep Up/Down inside a column; Left/Right move between them.
  final _menuScope = FocusScopeNode(debugLabel: 'ha menu');
  final _contentScope = FocusScopeNode(debugLabel: 'ha content');

  @override
  void dispose() {
    _menuScope.dispose();
    _contentScope.dispose();
    super.dispose();
  }

  /// Focuses the last focused row of the section, or its topmost one.
  void _focusContent() {
    final last = _contentScope.focusedChild;
    if (last != null && last.context != null) {
      last.requestFocus();
      return;
    }
    final nodes = _contentScope.traversalDescendants.where((n) => n.canRequestFocus && n.context != null).toList()
      ..sort((a, b) {
        final dy = a.rect.top.compareTo(b.rect.top);
        return dy != 0 ? dy : a.rect.left.compareTo(b.rect.left);
      });
    if (nodes.isNotEmpty) nodes.first.requestFocus();
  }

  KeyEventResult _menuKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    _focusContent();
    return KeyEventResult.handled;
  }

  KeyEventResult _contentKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.arrowLeft) return KeyEventResult.ignored;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !focused.focusInDirection(TraversalDirection.left)) _menuScope.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ha = context.read<HomeAssistantService>();
    if (ha.state != HaConnectionState.connected) return;
    setState(() => _loading = true);
    List<Object?> results = const [null, null];
    try {
      results = await Future.wait([ha.fetchStates(), ha.fetchRegistry()]);
    } catch (e) {
      debugPrint('Home Assistant data could not be loaded: $e');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      final states = results[0] as List<HaEntity>?;
      _data = states == null ? null : HaData(states, results[1] as HaRegistry?);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final connected = ha.state == HaConnectionState.connected;
    if (connected && _data == null && !_loading) WidgetsBinding.instance.addPostFrameCallback((_) => _load());

    Widget item(_Section section, IconData icon, String title, String subtitle, {bool enabled = true}) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) {
            if (focused && _section != section) setState(() => _section = section);
          },
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: FocusableSettingsTile(
              autofocus: section == _Section.connection,
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              onPressed: _focusContent,
            ),
          ),
        );

    return Scaffold(
      backgroundColor: Nebula.deep,
      body: Stack(
        children: [
          const Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _NebulaPainter()))),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 270,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                          child: Text('Home Assistant',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                          child: _StatusLine(ha: ha),
                        ),
                        Expanded(
                          child: FocusScope(
                            node: _menuScope,
                            onKeyEvent: _menuKey,
                            child: ListView(
                            children: [
                              item(_Section.connection, Icons.link_rounded, 'Connection', ha.url ?? 'Not set up'),
                              item(_Section.controls, Icons.toggle_on_rounded, 'Controls',
                                  '${ha.panelEntities.length} in the panel',
                                  enabled: connected),
                              item(_Section.arrange, Icons.reorder_rounded, 'Arrange', 'Order and names',
                                  enabled: connected),
                              item(_Section.dashboard, Icons.space_dashboard_rounded, 'Dashboard',
                                  ha.dashboardPath ?? 'None',
                                  enabled: connected),
                              item(_Section.cameras, Icons.videocam_rounded, 'Cameras', 'Direct streams, live, refresh',
                                  enabled: connected),
                              item(_Section.notices, Icons.notifications_active_rounded, 'Notices',
                                  context.watch<HaNoticeSettings>().enabled ? 'On' : 'Off',
                                  enabled: connected),
                            ],
                          ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: Nebula.surface.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(SettingsStyle.cardRadius),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: FocusScope(node: _contentScope, onKeyEvent: _contentKey, child: _content(ha, connected)),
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

  Widget _content(HomeAssistantService ha, bool connected) {
    if (_section != _Section.connection && !connected) {
      return const _Message('Connect to Home Assistant first.');
    }
    switch (_section) {
      case _Section.connection:
        return _ConnectionSection(onConnected: _load);
      case _Section.dashboard:
        return const _DashboardSection();
      case _Section.cameras:
        final data = _data;
        return data == null ? const Center(child: CircularProgressIndicator()) : _CamerasSection(data: data);
      case _Section.notices:
        final data = _data;
        return data == null ? const Center(child: CircularProgressIndicator()) : _NoticesSection(data: data);
      case _Section.controls:
      case _Section.arrange:
        final data = _data;
        if (data == null) {
          return _loading
              ? const Center(child: CircularProgressIndicator())
              : _Message('Could not load entities.', action: ('Try again', _load));
        }
        return _section == _Section.controls ? EntitiesSection(data: data) : _ArrangeSection(data: data);
    }
  }
}

/// States and registry loaded once for the screen.
class HaData {
  final Map<String, HaEntity> states;
  final HaRegistry? registry;

  HaData(List<HaEntity> list, this.registry) : states = {for (final e in list) e.entityId: e};
}

class _NebulaPainter extends CustomPainter {
  const _NebulaPainter();

  @override
  void paint(Canvas canvas, Size size) => Nebula.paintBackground(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _StatusLine extends StatelessWidget {
  final HomeAssistantService ha;

  const _StatusLine({required this.ha});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, String text) = switch (ha.state) {
      HaConnectionState.notConfigured => (
          Icons.link_off_rounded, ha.error == null ? Colors.white54 : Colors.orangeAccent, ha.error ?? 'Not connected'),
      HaConnectionState.checking => (Icons.sync_rounded, Colors.white70, 'Connecting...'),
      HaConnectionState.connected => (
          Icons.check_circle_rounded,
          Colors.lightGreenAccent,
          ['Connected', ha.locationName, if (ha.version != null) 'HA ${ha.version}'].whereType<String>().join(' · ')
        ),
      HaConnectionState.unauthorized => (Icons.key_off_rounded, Colors.orangeAccent, ha.error ?? 'Token rejected'),
      HaConnectionState.unreachable => (Icons.cloud_off_rounded, Colors.orangeAccent, ha.error ?? 'Unreachable'),
    };
    return Row(children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 6),
      Expanded(
        child: Text(text,
            style: Theme.of(context).textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    ]);
  }
}

class _Message extends StatelessWidget {
  final String text;
  final (String, VoidCallback)? action;

  const _Message(this.text, {this.action});

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
          if (action != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: action!.$2, child: Text(action!.$1)),
          ],
        ]),
      );
}

class _SectionList extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SectionList({required this.title, required this.children});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          ...children,
        ],
      );
}

class _ConnectionSection extends StatelessWidget {
  final VoidCallback onConnected;

  const _ConnectionSection({required this.onConnected});

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final small = Theme.of(context).textTheme.bodySmall;
    Future<void> after() async {
      if (ha.state == HaConnectionState.connected) onConnected();
    }

    return _SectionList(title: 'Connection', children: [
      FocusableSettingsTile(
        leading: const Icon(Icons.dns_rounded),
        title: const Text('Server address'),
        subtitle: Text(ha.url ?? 'e.g. 192.168.1.10 or homeassistant.local', style: small),
        onPressed: () async {
          final value = await askTvText(context,
              title: 'Server address',
              initial: ha.url ?? '',
              kind: TvTextKind.url,
              help: 'IP or host name, e.g. 192.168.1.10 or homeassistant.local. Port 8123 is tried first, then 80.');
          if (value != null) {
            await ha.setUrl(value);
            await after();
          }
        },
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.key_rounded),
        title: const Text('Access token'),
        subtitle: Text(ha.hasToken ? 'Saved (encrypted on this TV)' : 'Not set', style: small),
        onPressed: () async {
          final value = await askTvText(context,
              title: 'Access token',
              secret: true,
              help: 'In Home Assistant: your profile > Security > Long-lived access tokens > Create token.');
          if (value != null && value.trim().isNotEmpty) {
            await ha.setToken(value);
            await after();
          }
        },
      ),
      if (ha.isConfigured)
        FocusableSettingsTile(
          leading: const Icon(Icons.network_check_rounded),
          title: const Text('Test connection'),
          onPressed: ha.state == HaConnectionState.checking
              ? null
              : () async {
                  await ha.testConnection();
                  await after();
                },
        ),
      if (ha.url != null || ha.hasToken)
        FocusableSettingsTile(
          leading: const Icon(Icons.link_off_rounded),
          title: const Text('Disconnect'),
          subtitle: Text('Removes the address and token', style: small),
          onPressed: ha.disconnect,
        ),
    ]);
  }
}

class _CamerasSection extends StatelessWidget {
  final HaData data;

  const _CamerasSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final small = Theme.of(context).textTheme.bodySmall;
    final cameras = data.states.values.where((e) => e.domain == 'camera').toList()
      ..sort((a, b) => ha.nameOf(a).toLowerCase().compareTo(ha.nameOf(b).toLowerCase()));
    return _SectionList(title: 'Cameras', children: [
      RoundedSwitchListTile(
        value: ha.liveAllCameras,
        onChanged: ha.setLiveAllCameras,
        title: const Text('Live as soon as the panel opens'),
        subtitle: Text('Off: only the focused camera plays live', style: small),
        secondary: const Icon(Icons.play_circle_rounded),
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.refresh_rounded),
        title: Text('Picture refresh: every ${ha.cameraRefreshSeconds} s'),
        subtitle: Text('For cameras that are not playing live', style: small),
        onPressed: () {
          const choices = HomeAssistantService.cameraRefreshChoices;
          final i = choices.indexOf(ha.cameraRefreshSeconds);
          ha.setCameraRefreshSeconds(choices[(i + 1) % choices.length]);
        },
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          'Direct stream: the TV plays the camera itself over RTSP, with less delay and with sound. '
          'Without it the picture comes through Home Assistant. Most cameras can give an RTSP address; '
          'some need a camera account created in their own app first.',
          style: small,
        ),
      ),
      for (final camera in cameras)
        FocusableSettingsTile(
          leading: Icon(ha.rtspUrlOf(camera.entityId) != null ? Icons.bolt_rounded : Icons.videocam_outlined),
          title: Text(ha.nameOf(camera), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            ha.rtspUrlOf(camera.entityId) != null ? 'Direct stream (RTSP)' : 'Through Home Assistant',
            style: small,
          ),
          onPressed: () async {
            final value = await askTvText(context,
                title: 'Direct stream for ${ha.nameOf(camera)}',
                initial: ha.rtspUrlOf(camera.entityId) ?? '',
                kind: TvTextKind.url,
                help: 'e.g. rtsp://user:password@192.168.1.20:554/stream2. Leave empty to go through Home Assistant.');
            if (value != null && !await ha.setRtspUrl(camera.entityId, value) && context.mounted) {
              await showBadStreamUrl(context);
            }
          },
        ),
      if (cameras.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('No cameras in Home Assistant.', style: small)),
    ]);
  }
}

class _DashboardSection extends StatefulWidget {
  const _DashboardSection();

  @override
  State<_DashboardSection> createState() => _DashboardSectionState();
}

class _DashboardSectionState extends State<_DashboardSection> {
  Map<String, String>? _dashboards;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    context.read<HomeAssistantService>().fetchDashboards().then((value) {
      if (mounted) {
        setState(() {
          _dashboards = value;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final current = ha.dashboardPath;
    final small = Theme.of(context).textTheme.bodySmall;
    final dashboards = _dashboards ?? {if (current != null) current: current};

    Widget option(String? path, String title) => FocusableSettingsTile(
          leading: Icon(path == current ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
          title: Text(title),
          onPressed: () => ha.setDashboardPath(path),
        );

    return _SectionList(title: 'Dashboard', children: [
      if (current != null)
        RoundedSwitchListTile(
          value: ha.holdHomeOpensDashboard,
          onChanged: ha.setHoldHomeOpensDashboard,
          title: const Text('Hold Home opens the dashboard'),
          subtitle: Text('Back returns to the controls', style: small),
          secondary: const Icon(Icons.home_rounded),
        ),
      const SettingsGroupLabel('Show in the panel'),
      option(null, 'None (only controls)'),
      if (_loading)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
      else ...[
        if (_dashboards == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Could not list dashboards.', style: TextStyle(color: Colors.orangeAccent)),
          ),
        for (final entry in dashboards.entries) option(entry.key, entry.value),
      ],
    ]);
  }
}

class _NoticesSection extends StatefulWidget {
  final HaData data;

  const _NoticesSection({required this.data});

  @override
  State<_NoticesSection> createState() => _NoticesSectionState();
}

class _NoticesSectionState extends State<_NoticesSection> {
  bool _showAll = false;

  String _cornerLabel(String corner) => switch (corner) {
        'top_left' => 'Top left',
        'bottom_right' => 'Bottom right',
        'bottom_left' => 'Bottom left',
        _ => 'Top right',
      };

  T _next<T>(List<T> choices, T current) => choices[(choices.indexOf(current) + 1) % choices.length];

  @override
  Widget build(BuildContext context) {
    final notices = context.watch<HaNoticeSettings>();
    final ha = context.watch<HomeAssistantService>();
    final small = Theme.of(context).textTheme.bodySmall;
    final chosen = notices.sensors.toSet();

    final sensors = widget.data.states.values.where((e) => e.domain == 'binary_sensor').where((e) {
      if (_showAll || chosen.contains(e.entityId)) return true;
      return HaNoticeSettings.alertClasses.contains(e.attributes['device_class']);
    }).toList()
      ..sort((a, b) => ha.nameOf(a).toLowerCase().compareTo(ha.nameOf(b).toLowerCase()));

    return _SectionList(title: 'Notices', children: [
      RoundedSwitchListTile(
        value: notices.enabled,
        onChanged: notices.setEnabled,
        title: const Text('Show notices on the TV'),
        subtitle: Text('A small message in a corner over whatever you are watching', style: small),
        secondary: const Icon(Icons.notifications_active_rounded),
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.crop_free_rounded),
        title: Text('Position: ${_cornerLabel(notices.corner)}'),
        onPressed: () => notices.setCorner(_next(HaNoticeSettings.corners, notices.corner)),
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.timer_rounded),
        title: Text('Shown for ${notices.seconds} s'),
        onPressed: () => notices.setSeconds(_next(HaNoticeSettings.secondsChoices, notices.seconds)),
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.hourglass_bottom_rounded),
        title: Text('At most once every ${notices.cooldown} s per sensor'),
        onPressed: () => notices.setCooldown(_next(HaNoticeSettings.cooldownChoices, notices.cooldown)),
      ),
      RoundedSwitchListTile(
        value: notices.listenForEvents,
        onChanged: notices.setListenForEvents,
        title: const Text('Notices from Home Assistant automations'),
        subtitle: Text(
            'Fire the event tazama_notify with data message (and optional title, icon such as door or mdi:door, seconds) from an automation.',
            style: small),
        secondary: const Icon(Icons.bolt_rounded),
      ),
      FocusableSettingsTile(
        leading: const Icon(Icons.play_circle_outline_rounded),
        title: const Text('Show a test notice'),
        onPressed: () async {
          final shown = await showTvNotice('Hallway', message: 'Motion detected', icon: Icons.directions_walk_rounded, seconds: notices.seconds, corner: notices.corner);
          if (!shown && context.mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
                content: Text('Could not show it: turn on the Tazama accessibility service in Android settings.')));
          }
        },
      ),
      const SettingsGroupLabel('Sensors that trigger a notice'),
      for (final sensor in sensors)
        RoundedSwitchListTile(
          value: chosen.contains(sensor.entityId),
          onChanged: (v) => notices.setSensor(sensor.entityId, v),
          title: Text(ha.nameOf(sensor), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
              [
                widget.data.registry?.areaNameOf(sensor.entityId),
                sensor.attributes['device_class']?.toString(),
              ].whereType<String>().join(' · '),
              style: small),
          secondary: Icon(HaNoticeSettings.iconFor(sensor)),
        ),
      RoundedSwitchListTile(
        value: _showAll,
        onChanged: (v) => setState(() => _showAll = v),
        title: const Text('Show all binary sensors'),
        subtitle: Text('By default only motion, doors, smoke, water and similar', style: small),
        secondary: const Icon(Icons.visibility_rounded),
      ),
    ]);
  }
}

class _ArrangeSection extends StatelessWidget {
  final HaData data;

  const _ArrangeSection({required this.data});

  @override
  Widget build(BuildContext context) {
    final ha = context.watch<HomeAssistantService>();
    final small = Theme.of(context).textTheme.bodySmall;
    final ids = ha.panelEntities;
    if (ids.isEmpty) return const _Message('No controls chosen yet. Pick them under Controls.');

    String nameOf(String id) => data.states[id] == null ? (ha.aliases[id] ?? id) : ha.nameOf(data.states[id]!);

    return _SectionList(title: 'Arrange', children: [
      for (final (index, id) in ids.indexed)
        FocusableSettingsTile(
          leading: Icon(data.states[id] == null ? Icons.help_outline_rounded : haEntityIcon(data.states[id]!)),
          title: Text(nameOf(id)),
          subtitle: Text(
              ['${index + 1}', data.registry?.areaNameOf(id), id].whereType<String>().join(' · '),
              style: small),
          onPressed: () => _edit(context, ha, id, nameOf(id)),
        ),
    ]);
  }

  Future<void> _edit(BuildContext context, HomeAssistantService ha, String id, String name) async {
    final index = ha.panelEntities.indexOf(id);
    final last = ha.panelEntities.length - 1;
    Widget option(BuildContext context, String value, IconData icon, String label, {bool first = false}) =>
        FocusableSettingsTile(
          autofocus: first,
          leading: Icon(icon),
          title: Text(label),
          onPressed: () => Navigator.of(context).pop(value),
        );
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(name),
        children: [
          if (index > 0) option(context, 'top', Icons.vertical_align_top_rounded, 'Move to top'),
          if (index > 0) option(context, 'up', Icons.arrow_upward_rounded, 'Move up', first: true),
          if (index < last) option(context, 'down', Icons.arrow_downward_rounded, 'Move down', first: index == 0),
          option(context, 'rename', Icons.edit_rounded, 'Rename', first: index == 0 && last == 0),
          if (ha.aliases.containsKey(id)) option(context, 'reset', Icons.undo_rounded, 'Use Home Assistant name'),
          option(context, 'remove', Icons.delete_outline_rounded, 'Remove from panel'),
        ],
      ),
    );
    switch (choice) {
      case 'top':
        await ha.movePanelEntity(id, -index);
      case 'up':
        await ha.movePanelEntity(id, -1);
      case 'down':
        await ha.movePanelEntity(id, 1);
      case 'reset':
        await ha.setAlias(id, null);
      case 'remove':
        await ha.setPanelEntity(id, false);
      case 'rename':
        if (!context.mounted) return;
        final value = await askTvText(context, title: 'Name in the panel', initial: name);
        if (value != null) await ha.setAlias(id, value);
    }
  }
}
