import 'package:flauncher/models/web_shortcut.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/widgets/rounded_switch_list_tile.dart';
import 'package:flauncher/widgets/settings/focusable_settings_tile.dart';
import 'package:flauncher/widgets/settings/settings_theme.dart';
import 'package:flauncher/widgets/tv_text_prompt.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

const _urlHelp = 'e.g. svtplay.se or https://example.com/page. https:// is added if left out.';

/// Settings > Web shortcuts: websites that show up as apps and open in Tazama's own private browser.
class WebShortcutsPage extends StatelessWidget {
  static const String routeName = 'web_shortcuts';

  const WebShortcutsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final apps = context.watch<AppsService>();
    final body = Theme.of(context).textTheme.bodyMedium;
    final small = Theme.of(context).textTheme.bodySmall;

    return Column(
      children: [
        const SettingsPageHeader(title: 'Web shortcuts'),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SettingsGroupLabel('Shortcuts'),
                for (final shortcut in apps.webShortcuts)
                  FocusableSettingsTile(
                    leading: const Icon(Icons.public_rounded),
                    title: Text(shortcut.name, style: body, overflow: TextOverflow.ellipsis),
                    subtitle: Text(shortcut.url, style: small, overflow: TextOverflow.ellipsis),
                    onPressed: () => editWebShortcut(context, shortcut),
                  ),
                FocusableSettingsTile(
                  autofocus: true,
                  leading: const Icon(Icons.add_rounded),
                  title: Text('Add web shortcut', style: body),
                  subtitle: Text('A website as an app, with your own name', style: small),
                  onPressed: () => addWebShortcut(context),
                ),
                const SettingsGroupLabel('Privacy'),
                RoundedSwitchListTile(
                  value: apps.webKeepData,
                  onChanged: apps.setWebKeepData,
                  title: Text('Stay signed in', style: body),
                  subtitle: Text(
                    apps.webKeepData
                        ? 'Cookies and site data are kept. History, cache and form data are still cleared.'
                        : 'Nothing is kept: history, cookies, cache and site data are cleared when you leave.',
                    style: small,
                  ),
                  secondary: const Icon(Icons.cookie_outlined),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    'In a shortcut: arrows move the pointer and OK clicks. Hold OK to switch to key mode '
                    '(arrows jump between links). Back goes back a page, hold Back to close.',
                    style: small,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> addWebShortcut(BuildContext context) async {
  final apps = context.read<AppsService>();
  final url = await _askUrl(context, 'Website address');
  if (url == null || !context.mounted) return;
  final suggested = Uri.parse(url).host.replaceFirst(RegExp(r'^www\.'), '');
  final name = await askTvText(context, title: 'Name in the launcher', initial: suggested);
  if (name == null || name.trim().isEmpty) return;
  await apps.addWebShortcut(name.trim(), url);
}

Future<void> editWebShortcut(BuildContext context, WebShortcut shortcut) async {
  final apps = context.read<AppsService>();
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(shortcut.name),
      children: [
        _option(context, 'rename', Icons.edit_rounded, 'Rename', first: true),
        _option(context, 'url', Icons.link_rounded, 'Website address', subtitle: shortcut.url),
        _option(context, 'desktop', Icons.desktop_windows_rounded,
            shortcut.desktop ? 'Use the normal site' : 'Ask for the desktop site',
            subtitle: shortcut.desktop ? 'Now: desktop site' : 'Now: normal site'),
        _option(context, 'icon', Icons.image_rounded, 'Fetch the site icon again'),
        _option(context, 'remove', Icons.delete_outline_rounded, 'Remove shortcut'),
      ],
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'rename':
      final name = await askTvText(context, title: 'Name in the launcher', initial: shortcut.name);
      if (name != null && name.trim().isNotEmpty) await apps.updateWebShortcut(shortcut.id, name: name.trim());
    case 'url':
      final url = await _askUrl(context, 'Address for ${shortcut.name}', initial: shortcut.url);
      if (url != null) await apps.updateWebShortcut(shortcut.id, url: url);
    case 'desktop':
      await apps.updateWebShortcut(shortcut.id, desktop: !shortcut.desktop);
    case 'icon':
      final ok = await apps.refreshWebIcon(shortcut.id);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(ok ? 'Icon updated' : 'The site has no icon Tazama can show')));
      }
    case 'remove':
      await apps.removeWebShortcut(shortcut.id);
  }
}

Future<String?> _askUrl(BuildContext context, String title, {String initial = ''}) async {
  var help = _urlHelp;
  var value = initial;
  while (context.mounted) {
    final input = await askTvText(context, title: title, initial: value, kind: TvTextKind.url, help: help);
    if (input == null || input.trim().isEmpty) return null;
    final url = WebShortcut.normalizeUrl(input);
    if (url != null) return url;
    value = input;
    help = 'That is not a web address. $_urlHelp';
  }
  return null;
}

Widget _option(BuildContext context, String value, IconData icon, String label,
        {String? subtitle, bool first = false}) =>
    FocusableSettingsTile(
      autofocus: first,
      leading: Icon(icon),
      title: Text(label),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
      onPressed: () => Navigator.of(context).pop(value),
    );
