import 'dart:typed_data';

import 'package:flauncher/models/app.dart';
import 'package:flauncher/models/web_shortcut.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/widgets/app_actions.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class AppDetailsPage extends StatelessWidget {
  static const String routeName = "app_details_page";

  final App application;

  const AppDetailsPage({Key? key, required this.application}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    AppsService appsService = context.watch<AppsService>();
    final WebShortcut? web = appsService.webShortcutOf(application);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            FutureBuilder<Uint8List>(
              future: appsService.getAppIcon(application.packageName),
              builder: (context, snapshot) {
                if (snapshot.hasData && snapshot.data!.isNotEmpty) {
                  return Image.memory(snapshot.data!, width: 50, height: 50);
                }
                return Icon(web != null ? Icons.public_rounded : Icons.android_rounded, size: 50);
              },
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    application.name,
                    style: Theme.of(context).textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  Text(
                    web?.url ?? "v${application.version}",
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SettingsSectionDivider(),
        Expanded(
          child: AppActions(application: application, onDone: (_) => Navigator.of(context).pop()),
        ),
      ],
    );
  }
}
