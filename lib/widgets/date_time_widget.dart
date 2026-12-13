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

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'animated_character.dart';

class DateTimeWidget extends StatefulWidget {
  final Duration?   updateInterval;
  final String      _dateTimeFormatString;
  final TextStyle?  textStyle;
  final bool        animate;

  const DateTimeWidget(String dateTimeFormatString, {
    super.key,
    this.updateInterval,
    this.textStyle,
    this.animate = false,
  }) :
      _dateTimeFormatString = dateTimeFormatString;

  @override
  State<DateTimeWidget> createState() => _DateTimeWidgetState();
}

class _DateTimeWidgetState extends State<DateTimeWidget> {
  late DateFormat _dateFormat;
  late DateTime   _now;
  Timer?          _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();

    _dateFormat = DateFormat(widget._dateTimeFormatString, Platform.localeName);
    _now = clock.now();
    _schedule();
    // The CPU may have slept in standby; show the right time straight away.
    _lifecycle = AppLifecycleListener(onResume: _tick);
  }

  bool get _showsSeconds {
    final fmt = widget._dateTimeFormatString;
    return fmt.contains('s') || fmt.contains('S');
  }

  /// Fires on the next second or minute boundary (whichever the format shows),
  /// or after [DateTimeWidget.updateInterval] if that comes first, so the
  /// display never lags behind the real clock.
  void _schedule() {
    _timer?.cancel();
    final now = clock.now();
    final sinceSecond = Duration(milliseconds: now.millisecond, microseconds: now.microsecond);
    final toBoundary = _showsSeconds
        ? const Duration(seconds: 1) - sinceSecond
        : Duration(seconds: 60 - now.second) - sinceSecond;
    final interval = widget.updateInterval;
    _timer = Timer(interval != null && interval < toBoundary ? interval : toBoundary, _tick);
  }

  void _tick() {
    if (!mounted) return;
    setState(() => _now = clock.now());
    _schedule();
  }

  @override
  void didUpdateWidget(DateTimeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    final formatChanged = oldWidget._dateTimeFormatString != widget._dateTimeFormatString;
    if (formatChanged) {
      _dateFormat = DateFormat(widget._dateTimeFormatString, Platform.localeName);
    }
    if (formatChanged || oldWidget.updateInterval != widget.updateInterval) {
      _now = clock.now();
      _schedule();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final formattedText = _dateFormat.format(_now);

    if (widget.animate) {
      return AnimatedTimeDisplay(
        displayText: formattedText,
        textStyle: widget.textStyle,
      );
    }

    return Text(formattedText, style: widget.textStyle);
  }
}
