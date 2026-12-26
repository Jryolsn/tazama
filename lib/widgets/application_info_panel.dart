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

import 'package:flauncher/models/app.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/widgets/app_menu.dart';
import 'package:flauncher/widgets/side_panel_dialog.dart';
import 'package:flutter/material.dart';

/// Side panel around the shared [AppMenu], opened by holding OK on an app card.
class ApplicationInfoPanel extends StatelessWidget {
  final Category? category;
  final App application;

  const ApplicationInfoPanel({super.key, required this.category, required this.application});

  @override
  Widget build(BuildContext context) => SidePanelDialog(
        width: 300,
        isRightSide: false,
        child: AppMenu(
          application: application,
          category: category,
          onClose: (result) => Navigator.of(context).pop(result),
        ),
      );
}
