/*
 * Recent apps panel: apps opened since the TV started, to jump back into or close.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:typed_data';

import 'package:flauncher/models/app.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/recent_apps_service.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/side_panel_dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

Future<void> showRecentAppsPanel(BuildContext context) {
  context.read<RecentAppsService>().refresh();
  return showDialog(context: context, builder: (_) => const RecentAppsPanel());
}

/// "5 min ago" style age of [time].
String recentAge(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class RecentAppsPanel extends StatefulWidget {
  const RecentAppsPanel({super.key});

  @override
  State<RecentAppsPanel> createState() => _RecentAppsPanelState();
}

class _RecentAppsPanelState extends State<RecentAppsPanel> {
  String? _status;

  Future<void> _run(Future<CloseOutcome> Function() action) async {
    setState(() => _status = 'Closing…');
    final outcome = await action();
    if (mounted) setState(() => _status = closeOutcomeText(outcome));
  }

  @override
  Widget build(BuildContext context) {
    final recent = context.watch<RecentAppsService>();
    final apps = context.watch<AppsService>();
    final entries = [
      for (final r in recent.apps)
        if (apps.getApplication(r.packageName) case final App app) (r, app),
    ];
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60);

    return SidePanelDialog(
      width: 340,
      isRightSide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsPageHeader(title: 'Recent apps'),
          if (_status != null)
            Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: Text(_status!, style: small)),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text('No apps opened since the TV started.', style: small),
            )
          else ...[
            FocusableSettingsTile(
              autofocus: true,
              leading: const Icon(Icons.clear_all_rounded),
              title: const Text('Close all'),
              onPressed: recent.closing
                  ? null
                  : () => _run(() => recent.closeAll([for (final (r, _) in entries) r.packageName])),
            ),
            const SettingsSectionDivider(),
            Expanded(
              child: ListView(
                children: [
                  for (final (r, app) in entries)
                    _RecentRow(
                      key: ValueKey(r.packageName),
                      app: app,
                      age: recentAge(r.time),
                      onOpen: () {
                        Navigator.of(context).pop();
                        apps.launchApp(app);
                      },
                      onClose: recent.closing ? null : () => _run(() => recent.close(r.packageName)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// OK opens the app; Right moves to its close button.
class _RecentRow extends StatelessWidget {
  final App app;
  final String age;
  final VoidCallback onOpen;
  final VoidCallback? onClose;

  const _RecentRow({super.key, required this.app, required this.age, required this.onOpen, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: FocusableSettingsTile(
            leading: _AppIcon(app.packageName),
            title: Text(app.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(age, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54)),
            onPressed: onOpen,
          ),
        ),
        SettingsFocusCard(
          onPressed: onClose,
          builder: (context, highlighted) => Icon(
            Icons.close_rounded,
            size: 20,
            color: highlighted ? Colors.white : Colors.white54,
          ),
        ),
      ],
    );
  }
}

class _AppIcon extends StatefulWidget {
  final String packageName;

  const _AppIcon(this.packageName);

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  late final Future<Uint8List> _icon = context.read<AppsService>().getAppIcon(widget.packageName);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 32,
        height: 32,
        child: FutureBuilder<Uint8List>(
          future: _icon,
          builder: (_, snapshot) => snapshot.hasData && snapshot.data!.isNotEmpty
              ? Image.memory(snapshot.data!, gaplessPlayback: true)
              : const Icon(Icons.apps_rounded, size: 28),
        ),
      );
}
