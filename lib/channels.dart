
/// Platform channel names, kept in one place. The values are inherited from FLauncher and Arc and
/// must match the Java side (MainActivity, QuickPanelActivity), so don't change them on one side only.
library;

import 'package:flutter/services.dart';

const String mainMethodChannelName = 'me.efesser.flauncher/method';
const String appsEventChannelName = 'me.efesser.flauncher/event_apps';
const String networkEventChannelName = 'me.efesser.flauncher/event_network';
const String vpnEventChannelName = 'me.efesser.flauncher/event_vpn';
const String phoneLiveEventChannelName = 'com.jryolsn.tazama/phone_live';
const String quickPanelChannelName = 'arc/quick_panel';

const MethodChannel mainMethodChannel = MethodChannel(mainMethodChannelName);
