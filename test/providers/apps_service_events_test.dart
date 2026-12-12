import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flauncher/database.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks.mocks.dart';

Map<String, dynamic> _sysApp(String packageName, {String name = 'App'}) =>
    {'packageName': packageName, 'name': name, 'version': '1', 'sideloaded': false};

typedef _Listener = void Function(Map<String, dynamic>);

Future<(AppsService, _Listener)> _start(
  MockFLauncherChannel channel,
  FLauncherDatabase database,
  List<Map<String, dynamic>> systemApps,
) async {
  when(channel.getApplications()).thenAnswer((_) async => systemApps);
  when(channel.applicationExists(any)).thenAnswer((_) async => true);
  final service = AppsService(channel, database);
  await untilCalled(channel.addAppsChangedListener(any));
  final listener = verify(channel.addAppsChangedListener(captureAny)).captured.single as _Listener;
  return (service, listener);
}

/// Lets the serialized event handler finish.
Future<void> _settle() => Future.delayed(const Duration(milliseconds: 50));

bool _inCategory(AppsService service, String categoryName, String packageName) => service.categories
    .firstWhere((c) => c.name == categoryName)
    .applications
    .any((a) => a.packageName == packageName);

void main() {
  late FLauncherDatabase database;
  late MockFLauncherChannel channel;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    database = FLauncherDatabase.inMemory();
    channel = MockFLauncherChannel();
  });

  tearDown(() => database.close());

  test('hidden app stays hidden after PACKAGE_CHANGED, PACKAGE_ADDED and PACKAGES_AVAILABLE', () async {
    final (service, listener) = await _start(channel, database, [_sysApp('a.b')]);
    expect(_inCategory(service, 'All Apps', 'a.b'), isTrue);

    await service.hideApplication(service.applications.single);
    expect(_inCategory(service, 'All Apps', 'a.b'), isFalse);

    listener({'action': 'PACKAGE_CHANGED', 'activityInfo': _sysApp('a.b')});
    await _settle();
    listener({'action': 'PACKAGE_ADDED', 'activityInfo': _sysApp('a.b')});
    await _settle();
    listener({'action': 'PACKAGES_AVAILABLE', 'activitiesInfo': [_sysApp('a.b')]});
    await _settle();

    expect(_inCategory(service, 'All Apps', 'a.b'), isFalse);
    expect(service.applications.single.hidden, isTrue);
  });

  test('update keeps lastLaunchedAt and does not duplicate the app', () async {
    final (service, listener) = await _start(channel, database, [_sysApp('a.b'), _sysApp('c.d')]);
    final launched = DateTime(2026, 1, 1);
    service.applications.firstWhere((a) => a.packageName == 'a.b').lastLaunchedAt = launched;

    listener({'action': 'PACKAGE_CHANGED', 'activityInfo': _sysApp('a.b')});
    await _settle();

    final app = service.applications.firstWhere((a) => a.packageName == 'a.b');
    expect(app.lastLaunchedAt, launched);
    final allApps = service.categories.firstWhere((c) => c.name == 'All Apps').applications;
    expect(allApps.where((a) => a.packageName == 'a.b').length, 1);
  });

  test('app hidden at start comes back to its category when shown', () async {
    final (first, _) = await _start(channel, database, [_sysApp('a.b')]);
    await first.hideApplication(first.applications.single);

    // Restart the service on the same database: the app is hidden from the start.
    final channel2 = MockFLauncherChannel();
    final (service, _) = await _start(channel2, database, [_sysApp('a.b')]);
    expect(_inCategory(service, 'All Apps', 'a.b'), isFalse);

    await service.showApplication(service.applications.single);
    await service.showApplication(service.applications.single);

    final allApps = service.categories.firstWhere((c) => c.name == 'All Apps').applications;
    expect(allApps.where((a) => a.packageName == 'a.b').length, 1);
  });

  test('PACKAGE_ADDED with no categories does not throw', () async {
    final (service, listener) = await _start(channel, database, [_sysApp('a.b')]);
    for (final category in service.categories) {
      await service.deleteCategory(category);
    }
    expect(service.categories, isEmpty);

    final errors = <Object>[];
    await runZonedGuarded(() async {
      listener({'action': 'PACKAGE_ADDED', 'activityInfo': _sysApp('new.app')});
      await _settle();
    }, (e, _) => errors.add(e));

    expect(errors, isEmpty);
    expect(service.applications.map((a) => a.packageName), contains('new.app'));
  });

  test('section order in memory matches the database after addCategory', () async {
    final (service, _) = await _start(channel, database, [_sysApp('a.b')]);
    await service.addCategory('One');
    await service.addCategory('Two');

    final fromDb = await database.getCategories();
    fromDb.sort((a, b) => a.order.compareTo(b.order));
    expect(
      service.launcherSections.whereType<Category>().map((c) => c.name).toList(),
      fromDb.map((c) => c.name).toList(),
    );
    expect(service.launcherSections.first, isA<Category>().having((c) => c.name, 'name', 'Two'));
  });

  test('uninstall removes the custom banner key', () async {
    SharedPreferences.setMockInitialValues({'custom_banner_a.b': '/nonexistent/banner.png'});
    final (_, listener) = await _start(channel, database, [_sysApp('a.b')]);

    listener({'action': 'PACKAGE_REMOVED', 'packageName': 'a.b'});
    await _settle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('custom_banner_a.b'), isFalse);
  });

  test('start retries when getApplications fails', () async {
    var calls = 0;
    when(channel.getApplications()).thenAnswer((_) async {
      if (calls++ == 0) throw Exception('boom');
      return [_sysApp('a.b')];
    });
    when(channel.applicationExists(any)).thenAnswer((_) async => true);
    final service = AppsService(channel, database);
    await untilCalled(channel.addAppsChangedListener(any)).timeout(const Duration(seconds: 10));
    expect(service.initialized, isTrue);
    expect(service.initError, isNull);
    expect(service.applications.single.packageName, 'a.b');
  });
}
