import 'package:clock/clock.dart';
import 'package:flauncher/widgets/date_time_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets("minute clock changes on the minute boundary, not a minute after creation", (tester) async {
    var now = DateTime(2026, 12, 12, 12, 0, 50);
    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: DateTimeWidget("HH:mm", updateInterval: Duration(minutes: 1)),
      ));
      expect(find.text("12:00"), findsOneWidget);

      now = now.add(const Duration(seconds: 11));
      await tester.pump(const Duration(seconds: 11));
      expect(find.text("12:01"), findsOneWidget);

      now = now.add(const Duration(seconds: 60));
      await tester.pump(const Duration(seconds: 60));
      expect(find.text("12:02"), findsOneWidget);
    });
  });

  testWidgets("shows the current time as soon as the app resumes", (tester) async {
    var now = DateTime(2026, 12, 12, 12, 0, 0);
    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: DateTimeWidget("HH:mm"),
      ));
      expect(find.text("12:00"), findsOneWidget);

      now = DateTime(2026, 12, 12, 14, 30, 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text("14:30"), findsOneWidget);
    });
  });
}
