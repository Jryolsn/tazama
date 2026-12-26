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
import 'package:flauncher/widgets/focus_keyboard_listener.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/launcher_section_panel_page.dart';
import 'package:flauncher/widgets/settings/settings_panel.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/settings/web_shortcuts_page.dart';
import 'package:flauncher/widgets/tv_media_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

enum AppMenuResult { none, reorderApp }

/// The one app menu, shown from the taskbar (hold OK) and from Settings > Apps.
/// [category] is set when opened from a category row and adds the row's own actions.
/// Toggles keep the menu open; actions that leave it call [onClose].
class AppMenu extends StatefulWidget {
  final App application;
  final Category? category;
  final void Function(AppMenuResult result) onClose;

  const AppMenu({super.key, required this.application, required this.onClose, this.category});

  @override
  State<AppMenu> createState() => _AppMenuState();
}

class _AppMenuState extends State<AppMenu> {
  late Future<bool> _hasCustomBanner;
  late Future<Uint8List> _icon;

  App get app => widget.application;

  // The menu opens while OK is still held (long press). Ignore that held press
  // until OK is pressed again, or its repeats would trigger the focused tile.
  bool _okArmed = false;

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!longPressableKeys.contains(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _okArmed = true;
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent || !_okArmed) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    final apps = context.read<AppsService>();
    _hasCustomBanner = apps.hasCustomBanner(app.packageName);
    _icon = apps.getAppIcon(app.packageName);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final apps = context.watch<AppsService>();
    // Nullable so the menu still renders where these services are not provided (tests, previews).
    final lock = context.watch<AppLockService?>();
    final vpn = context.watch<VpnGuardService?>();
    final recent = context.read<RecentAppsService?>();
    final web = apps.webShortcutOf(app);
    final category = widget.category;
    final favorite = apps.isAppInFavorites(app);
    final locked = lock?.isLocked(app.packageName) ?? false;
    final guarded = vpn?.isGuarded(app.packageName) ?? false;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, web),
          const SizedBox(height: 12),
          const SettingsSectionDivider(),
          Expanded(
            child: ListView(
              children: [
                _tile(Icons.open_in_new_rounded, l.open, () async {
                  await apps.launchApp(app);
                  widget.onClose(AppMenuResult.none);
                }, autofocus: true),
                if (recent != null && web == null && !WebShortcut.isWebPackage(app.packageName))
                  _tile(Icons.close_rounded, 'Close app', () async {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    widget.onClose(AppMenuResult.none);
                    final outcome = await recent.close(app.packageName);
                    if (outcome.failed > 0 || !outcome.available) {
                      messenger?.showSnackBar(SnackBar(content: Text(closeOutcomeText(outcome))));
                    }
                  }),
                if (category?.sort == CategorySort.manual)
                  _tile(Icons.open_with_rounded, l.reorder, () => widget.onClose(AppMenuResult.reorderApp)),
                _tile(
                  favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  favorite ? l.removeFromFavorites : l.addToFavorites,
                  () => apps.toggleFavorite(app),
                ),
                if (!app.hidden)
                  _tile(
                    Icons.add_box_rounded,
                    l.addToCategory,
                    () => showDialog<Category>(context: context, builder: (_) => AddToCategoryDialog(app)),
                  ),
                if (category != null) ...[
                  _tile(Icons.delete_sweep_rounded, l.removeFrom(category.name), () async {
                    await apps.removeFromCategory(app, category);
                    widget.onClose(AppMenuResult.none);
                  }),
                  _tile(Icons.tune_rounded, 'Edit ${category.name}', () => _editCategory(category)),
                ],
                const SettingsSectionDivider(),
                _tile(
                  app.hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                  app.hidden ? l.show : l.hide,
                  () async {
                    if (app.hidden) {
                      await apps.showApplication(app);
                    } else {
                      await apps.hideApplication(app);
                    }
                    widget.onClose(AppMenuResult.none);
                  },
                ),
                if (lock != null)
                  _tile(
                    locked ? Icons.lock_open_rounded : Icons.lock_rounded,
                    locked ? 'Unlock' : 'Lock',
                    () => lock.toggleLock(app.packageName),
                  ),
                if (vpn != null)
                  _tile(
                    guarded ? Icons.vpn_lock_rounded : Icons.vpn_key_rounded,
                    guarded ? "Don't require VPN" : 'Require VPN',
                    () => vpn.toggleGuarded(app.packageName),
                  ),
                const SettingsSectionDivider(),
                FutureBuilder<bool>(
                  future: _hasCustomBanner,
                  builder: (context, snapshot) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _tile(Icons.image_search_rounded, l.setCustomBanner, _setBanner),
                      if (snapshot.data ?? false) _tile(Icons.hide_image_rounded, l.clearCustomBanner, _clearBanner),
                    ],
                  ),
                ),
                const SettingsSectionDivider(),
                if (web != null)
                  _tile(Icons.edit_rounded, 'Edit web shortcut', () => editWebShortcut(context, web))
                else
                  _tile(Icons.info_rounded, l.appInfo, () => apps.openAppInfo(app)),
                _tile(Icons.delete_rounded, web != null ? 'Remove shortcut' : l.uninstall, () async {
                  await apps.uninstallApp(app);
                  widget.onClose(AppMenuResult.none);
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, WebShortcut? web) {
    final theme = Theme.of(context).textTheme;
    return Row(
      children: [
        FutureBuilder<Uint8List>(
          future: _icon,
          builder: (context, snapshot) => snapshot.hasData && snapshot.data!.isNotEmpty
              ? Image.memory(snapshot.data!, width: 44, height: 44)
              : Icon(web != null ? Icons.public_rounded : Icons.android_rounded, size: 44),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(app.name, style: theme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(web?.url ?? 'v${app.version}', style: theme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(IconData icon, String title, VoidCallback onTap, {bool autofocus = false}) => FocusableSettingsTile(
    autofocus: autofocus,
    leading: Icon(icon),
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    onPressed: onTap,
  );

  void _editCategory(Category category) {
    final sections = context.read<AppsService>().launcherSections;
    final index = sections.indexWhere((s) => s is Category && s.id == category.id);
    final navigator = Navigator.of(context);
    widget.onClose(AppMenuResult.none);
    if (index >= 0) {
      showDialog(
        context: navigator.context,
        builder: (_) => SettingsPanel(initialRoute: LauncherSectionPanelPage.routeName, initialArguments: index),
      );
    }
  }

  Future<void> _setBanner() async {
    final l = AppLocalizations.of(context)!;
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
      if (mounted) setState(() => _hasCustomBanner = apps.hasCustomBanner(app.packageName));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.customBannerSetFailed(e.toString()))));
      }
    }
  }

  Future<void> _clearBanner() async {
    final l = AppLocalizations.of(context)!;
    final apps = context.read<AppsService>();
    try {
      await apps.removeCustomAppBanner(app.packageName);
      if (mounted) setState(() => _hasCustomBanner = apps.hasCustomBanner(app.packageName));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.customBannerClearFailed(e.toString()))));
      }
    }
  }
}
