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

import 'dart:typed_data';

import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flauncher/models/app.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/providers/app_lock_service.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/widgets/application_info_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../mocks.dart';
import '../mocks.mocks.dart';

void main() {
  setUpAll(() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.window.physicalSizeTestValue = const Size(1280, 720);
    binding.window.devicePixelRatioTestValue = 1.0;
    binding.platformDispatcher.textScaleFactorTestValue = 0.8;
  });

  testWidgets("'Open' calls launchApp on AppsService", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    when(appsService.applications).thenReturn([app]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, null, app);

    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    verify(appsService.launchApp(app));
  });

  testWidgets("'Hide' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
      hidden: false,
    );
    when(appsService.categories).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, category, app);

    await tester.scrollUntilVisible(find.text("Hide"), 50);
    await tester.tap(find.text("Hide"));
    await tester.pumpAndSettle();
    verify(appsService.hideApplication(app));
  });

  testWidgets("'Remove from...' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    when(appsService.categories).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, category, app);

    await tester.scrollUntilVisible(find.text("Remove from Category 1"), 50);
    await tester.tap(find.text("Remove from Category 1"));
    await tester.pumpAndSettle();
    verify(appsService.removeFromCategory(app, category));
  });

  testWidgets("'App info' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    when(appsService.categories).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final appInfoFinder = find.text("Application info");
    await tester.scrollUntilVisible(appInfoFinder, 50);
    await tester.tap(appInfoFinder);
    await tester.pumpAndSettle();
    verify(appsService.openAppInfo(app));
  });

  testWidgets("Menu from a category row has Lock, like Settings > Apps", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(packageName: "me.efesser.flauncher", name: "FLauncher", version: "1.0.0");
    when(appsService.categories).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, category, app);

    await tester.scrollUntilVisible(find.text("Lock"), 50);
    expect(find.text("Lock"), findsOneWidget);
  });

  testWidgets("OK still held from the long press does not open the app", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(packageName: "me.efesser.flauncher", name: "FLauncher", version: "1.0.0");
    when(appsService.applications).thenReturn([app]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    // OK goes down on the app card; the menu opens while it is still held.
    await tester.pumpWidget(const SizedBox());
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await _pumpWidgetWithProviders(tester, appsService, null, app);

    for (var i = 0; i < 5; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    verifyNever(appsService.launchApp(any));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    verify(appsService.launchApp(app));
  });

  testWidgets("'Uninstall' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    when(appsService.categories).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
    when(appsService.isAppInFavorites(any)).thenReturn(false);
    when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));

    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final uninstallFinder = find.text("Uninstall");
    await tester.scrollUntilVisible(uninstallFinder, 50);
    await tester.tap(uninstallFinder);
    await tester.pumpAndSettle();
    verify(appsService.uninstallApp(app));
  });
}

Future<void> _pumpWidgetWithProviders(
  WidgetTester tester,
  AppsService appsService,
  Category? category,
  App application,
) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppsService>.value(value: appsService),
        ChangeNotifierProvider<AppLockService?>(create: (_) => AppLockService()),
      ],
      builder: (_, __) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ApplicationInfoPanel(
            category: category,
            application: application,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
