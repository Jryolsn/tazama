/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'package:flauncher/widgets/app_actions.dart';
import 'package:flauncher/widgets/side_panel_dialog.dart';
import 'package:flutter/material.dart';

import '../models/app.dart';
import '../models/category.dart';

typedef ApplicationInfoPanelResult = AppActionResult;

/// Holding OK on an app: the same menu as Settings > Apps > <app>, plus the category items.
class ApplicationInfoPanel extends StatelessWidget {
  final Category? category;
  final App application;
  final ImageProvider? applicationIcon;

  const ApplicationInfoPanel({
    super.key,
    required this.category,
    required this.application,
    this.applicationIcon,
  });

  @override
  Widget build(BuildContext context) {
    return SidePanelDialog(
      width: 300,
      isRightSide: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (applicationIcon != null)
                Image(image: applicationIcon!, width: 50)
              else
                const Icon(Icons.image_not_supported_rounded),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  application.name,
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            "${application.packageName} · v${application.version}",
            style: Theme.of(context).textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
          const Divider(),
          Expanded(
            child: AppActions(
              application: application,
              category: category,
              onDone: (result) => Navigator.of(context).pop(result),
            ),
          ),
        ],
      ),
    );
  }
}
