import 'package:flauncher/widgets/recent_apps_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("recentAge reads as minutes, hours and days", () {
    final now = DateTime(2026, 12, 26, 12);
    expect(recentAge(now.subtract(const Duration(seconds: 20)), now: now), 'Just now');
    expect(recentAge(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
    expect(recentAge(now.subtract(const Duration(hours: 3)), now: now), '3 h ago');
    expect(recentAge(now.subtract(const Duration(days: 2)), now: now), '2 d ago');
  });
}
