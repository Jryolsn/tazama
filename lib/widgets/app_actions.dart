/*
 * The one menu for an app, shown both when holding OK on an app and in Settings > Apps.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:io';

import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flauncher/models/app.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/models/web_shortcut.dart';
import 'package:flauncher/providers/app_lock_service.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/recent_apps_service.dart';
import 'package:flauncher/providers/vpn_guard_service.dart';
import 'package:flauncher/widgets/add_to_category_dialog.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/launcher_section_panel_page.dart';
import 'package:flauncher/widgets/settings/settings_panel.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/settings/web_shortcuts_page.dart';
import 'package:flauncher/widgets/tv_media_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

enum AppActionResult { none, reorderApp }

/// Everything that can be done to [application]. [category] adds the category items (reorder, remove,
/// edit) when the menu was opened from a row. [onDone] closes the menu.
class AppActions extends StatefulWidget {
  final App application;
  final Category? category;
  final void Function(AppActionResult result) onDone;

  const AppActions({super.key, required this.application, required this.onDone, this.category});

  @override
  State<AppActions> createState() => _AppActionsState();
}

class _AppActionsState extends State<AppActions> {
  late Future<bool> _hasCustomBanner;

  @override
  void initState() {
    super.initState();
    _hasCustomBanner = context.read<AppsService>().hasCustomBanner(widget.application.packageName);
  }

  void _refreshBanner() => setState(() {
        _hasCustomBanner = context.read<AppsService>().hasCustomBanner(widget.application.packageName);
      });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final apps = context.watch<AppsService>();
    final lock = context.watch<AppLockService>();
    final vpn = context.watch<VpnGuardService>();
    final pkg = widget.application.packageName;
    // The passed app can be stale after hide/show; the service holds the current one.
    final app = apps.getApplication(pkg) ?? widget.application;
    final web = WebShortcut.isWebPackage(pkg) ? apps.webShortcutOf(app) : null;
    final isWeb = WebShortcut.isWebPackage(pkg);
    final category = widget.category;
    final favorite = apps.isAppInFavorites(app);
    final locked = lock.isLocked(pkg);
    final guarded = vpn.isGuarded(pkg);

    return ListView(
      children: [
        _tile(Icons.open_in_new_rounded, l.open, autofocus: true, onTap: () async {
          await apps.launchApp(app);
          widget.onDone(AppActionResult.none);
        }),
        if (!isWeb)
          _tile(Icons.close_rounded, 'Close app', onTap: () async {
            final messenger = ScaffoldMessenger.maybeOf(context);
            final recent = context.read<RecentAppsService>();
            widget.onDone(AppActionResult.none);
            final outcome = await recent.close(pkg);
            if (outcome.failed > 0 || !outcome.available) {
              messenger?.showSnackBar(SnackBar(content: Text(closeOutcomeText(outcome))));
            }
          }),
        _tile(favorite ? Icons.star_rounded : Icons.star_border_rounded,
            favorite ? l.removeFromFavorites : l.addToFavorites,
            onTap: () => apps.toggleFavorite(app)),
        _tile(locked ? Icons.lock_open_rounded : Icons.lock_rounded, locked ? 'Unlock' : 'Lock',
            onTap: () => lock.toggleLock(pkg)),
        _tile(guarded ? Icons.vpn_lock_rounded : Icons.vpn_key_rounded,
            guarded ? "Don't require VPN" : 'Require VPN',
            onTap: () => vpn.toggleGuarded(pkg)),
        const SettingsSectionDivider(),
        if (!app.hidden)
          _tile(Icons.add_box_rounded, l.addToCategory,
              onTap: () => showDialog<Category>(context: context, builder: (_) => AddToCategoryDialog(app))),
        if (category?.sort == CategorySort.manual)
          _tile(Icons.open_with_rounded, l.reorder, onTap: () => widget.onDone(AppActionResult.reorderApp)),
        if (category != null)
          _tile(Icons.delete_sweep_rounded, l.removeFrom(category.name), onTap: () async {
            await apps.removeFromCategory(app, category);
            widget.onDone(AppActionResult.none);
          }),
        if (category != null)
          _tile(Icons.tune_rounded, 'Edit ${category.name}', onTap: () {
            final index = apps.launcherSections.indexWhere((s) => s is Category && s.id == category.id);
            final rootContext = Navigator.of(context, rootNavigator: true).context;
            widget.onDone(AppActionResult.none);
            if (index >= 0) {
              showDialog(
                context: rootContext,
                builder: (_) => SettingsPanel(initialRoute: LauncherSectionPanelPage.routeName, initialArguments: index),
              );
            }
          }),
        _tile(app.hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded, app.hidden ? l.show : l.hide,
            onTap: () => app.hidden ? apps.showApplication(app) : apps.hideApplication(app)),
        const SettingsSectionDivider(),
        _tile(Icons.image_search_rounded, l.setCustomBanner, onTap: () => _pickBanner(app, l)),
        FutureBuilder<bool>(
          future: _hasCustomBanner,
          builder: (context, snapshot) => snapshot.data == true
              ? _tile(Icons.hide_image_rounded, l.clearCustomBanner, onTap: () async {
                  try {
                    await apps.removeCustomAppBanner(pkg);
                  } catch (e) {
                    _snack(l.customBannerClearFailed(e.toString()));
                  }
                  if (mounted) _refreshBanner();
                })
              : const SizedBox.shrink(),
        ),
        const SettingsSectionDivider(),
        if (web != null)
          _tile(Icons.edit_rounded, 'Edit web shortcut', onTap: () => editWebShortcut(context, web))
        else if (!isWeb)
          _tile(Icons.info_rounded, l.appInfo, onTap: () => apps.openAppInfo(app)),
        _tile(Icons.delete_rounded, isWeb ? 'Remove shortcut' : l.uninstall, onTap: () async {
          await apps.uninstallApp(app);
          widget.onDone(AppActionResult.none);
        }),
      ],
    );
  }

  Future<void> _pickBanner(App app, AppLocalizations l) async {
    final apps = context.read<AppsService>();
    try {
      final media = await TvMediaPicker.show(context, mode: TvMediaPickerMode.image);
      if (media == null) return;
      final docDir = await getApplicationDocumentsDirectory();
      final safeName = app.packageName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final saved = File('${docDir.path}/custom_banner_$safeName.png');
      if (await File(media.path).exists()) {
        await File(media.path).copy(saved.path);
      } else {
        final bytes = await FLauncherChannel().loadContentUriImage(media.uri);
        await saved.writeAsBytes(bytes, flush: true);
      }
      await apps.setCustomAppBanner(app.packageName, saved.path);
      if (mounted) _refreshBanner();
    } catch (e) {
      _snack(l.customBannerSetFailed(e.toString()));
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _tile(IconData icon, String title, {required VoidCallback onTap, bool autofocus = false}) =>
      FocusableSettingsTile(
        autofocus: autofocus,
        leading: Icon(icon),
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        onPressed: onTap,
      );
}
