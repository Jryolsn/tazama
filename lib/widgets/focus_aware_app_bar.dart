import 'package:flauncher/widgets/settings/settings_panel.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/launcher_state.dart';
import '../providers/network_service.dart';
import '../providers/settings_service.dart';
import 'app_bar_focus_ring.dart';
import 'date_time_widget.dart';
import 'network_widget.dart';
import 'phone_live_indicator.dart';
import 'vpn_indicator.dart';
import 'settings/vpn_guard_page.dart';
import '../providers/phone_live_service.dart';
import '../providers/vpn_guard_service.dart';
import '../flauncher_channel.dart';
import 'package:flauncher/nebula_theme.dart';

class FocusAwareAppBar extends StatefulWidget implements PreferredSizeWidget
{
  const FocusAwareAppBar({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() {
    return FocusAwareAppBarState();
  }

  @override
  Size get preferredSize => Size.fromHeight(kToolbarHeight);
}

class FocusAwareAppBarState extends State<FocusAwareAppBar>
{
  bool focused = false;
  late FocusNode _settingsFocusNode;

  @override
  void initState() {
    super.initState();
    _settingsFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _settingsFocusNode.dispose();
    super.dispose();
  }

  void focusSettings() {
    _settingsFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsService, ({bool autoHide})>(
      selector: (_, settings) => (autoHide: settings.autoHideAppBarEnabled),
      builder: (context, data, widget) {
        final isVisible = focused || !data.autoHide;

        return Focus(
          canRequestFocus: false,
          onFocusChange: (hasFocus) {
            if (hasFocus) {
              context.read<LauncherState>().setAppGridFocused(false);
            }
            setState(() {
              focused = hasFocus;
            });
          },
          child: IgnorePointer(
            ignoring: !isVisible,
            child: AnimatedOpacity(
              curve: Curves.easeInOut,
              duration: const Duration(milliseconds: 200),
              opacity: isVisible ? 1.0 : 0.0,
              child: ClipRect(
                child: AnimatedContainer(
                  curve: Curves.decelerate,
                  duration: const Duration(milliseconds: 200),
                  height: isVisible ? kToolbarHeight : 0,
                  child: OverflowBox(
                    minHeight: 0,
                    maxHeight: kToolbarHeight,
                    alignment: Alignment.topCenter,
                    child: widget!,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: RepaintBoundary(
        child: AppBar(
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: Colors.transparent,
          // Left side: Settings, Network indicator
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Settings button
              AppBarFocusRing(
                focusNode: _settingsFocusNode,
                onPressed: () => showDialog(context: context, builder: (_) => const SettingsPanel()),
                semanticLabel: 'Settings',
                child: const Icon(
                  Icons.settings_rounded,
                  size: 20,
                  color: Colors.white,
                  shadows: [
                    Shadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 2)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Network indicator (conditionally shown)
              Selector<SettingsService, bool>(
                selector: (_, settings) => settings.showNetworkIndicatorInStatusBar,
                builder: (context, showNetwork, _) => showNetwork
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AppBarFocusRing(
                        onPressed: () => context.read<NetworkService>().openWifiSettings(),
                        semanticLabel: 'Network',
                        child: const NetworkWidget(),
                      ),
                    )
                  : const SizedBox.shrink(),
              ),
              // VPN: provider, place and address (only while a VPN is up or an app needs one)
              Selector<VpnGuardService, bool>(
                selector: (_, vpn) => vpn.status.up || vpn.guardedPackages.isNotEmpty,
                builder: (context, show, _) => show
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AppBarFocusRing(
                        onPressed: () => showDialog(
                          context: context,
                          builder: (_) => const SettingsPanel(initialRoute: VpnGuardPage.routeName),
                        ),
                        semanticLabel: 'VPN',
                        child: const VpnIndicator(),
                      ),
                    )
                  : const SizedBox.shrink(),
              ),
              // Phone casting or camera (Tazama Link): back to Phone camera after leaving it
              Selector<PhoneLiveService, bool>(
                selector: (_, phone) => phone.live,
                builder: (context, show, _) => show
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AppBarFocusRing(
                        onPressed: () => FLauncherChannel().openPhoneCamera(),
                        semanticLabel: 'Phone',
                        child: const PhoneLiveIndicator(),
                      ),
                    )
                  : const SizedBox.shrink(),
              ),
            ],
          ),
          // Right side: Date/Time only
          actions: [
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 32),
              child: Selector<SettingsService,
                  ({
                    bool showDateInStatusBar,
                    bool showTimeInStatusBar,
                    String dateFormat,
                    String timeFormat })>(
                // Orbit and Aurora show their own big clock.
                selector: (context, service) => (
                showDateInStatusBar: service.showDateInStatusBar,
                showTimeInStatusBar: service.showTimeInStatusBar,
                dateFormat: service.dateFormat,
                timeFormat: service.timeFormat),
                builder: (context, dateTimeSettings, _) {
                  // Define standard text style
                  const textStyle = TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 0.4,
                    color: Nebula.text,
                    shadows: Nebula.textShadow,
                  );

                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Date
                      if (dateTimeSettings.showDateInStatusBar)
                        DateTimeWidget(
                          dateTimeSettings.dateFormat,
                          key: const Key("statusbar_date"),
                          updateInterval: const Duration(minutes: 1),
                          textStyle: textStyle,
                        ),
                      
                      if (dateTimeSettings.showDateInStatusBar && dateTimeSettings.showTimeInStatusBar)
                          const SizedBox(width: 16),

                      // Clock
                      if (dateTimeSettings.showTimeInStatusBar)
                        DateTimeWidget(
                          dateTimeSettings.timeFormat,
                          key: const Key("statusbar_clock"),
                          updateInterval: const Duration(minutes: 1),
                          textStyle: textStyle.copyWith(fontWeight: FontWeight.bold),
                        ),
                    ]
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

