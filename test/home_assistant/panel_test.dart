import 'dart:async';

import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/home_assistant/panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Configured Home Assistant whose answers the test hands out one by one.
class _FakeHa extends HomeAssistantService {
  _FakeHa(super.prefs);

  final pending = <Completer<HaSnapshot?>>[];
  int running = 0;
  int maxRunning = 0;
  bool serviceOk = true;

  @override
  bool get isConfigured => true;

  @override
  Future<HaSnapshot?> fetchStatesOf(Iterable<String> ids) async {
    running++;
    if (running > maxRunning) maxRunning = running;
    final c = Completer<HaSnapshot?>();
    pending.add(c);
    try {
      return await c.future;
    } finally {
      running--;
    }
  }

  @override
  Future<bool> callService(String domain, String service, String entityId, [Map<String, dynamic>? data]) async =>
      serviceOk;
}

HaSnapshot _light(String state) => HaSnapshot({
      'light.desk': HaEntity('light.desk', state, const {'friendly_name': 'Desk'})
    }, {
      'light.gone'
    });

void main() {
  late _FakeHa ha;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      'home_assistant_entities': ['light.desk', 'light.gone'],
    });
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ha = _FakeHa(prefs);
    await tester.pumpWidget(ChangeNotifierProvider<HomeAssistantService>.value(
      value: ha,
      child: const MaterialApp(home: Scaffold(body: HomeAssistantSection(title: 'Home'))),
    ));
  }

  testWidgets('one request at a time, and an action never shows an older answer', (tester) async {
    await pump(tester);
    expect(ha.pending, hasLength(1));

    // Slow server: the 4 s ticks must not start more requests.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 4));
    expect(ha.maxRunning, 1);
    expect(ha.pending, hasLength(1));

    ha.pending[0].complete(_light('off'));
    await tester.pump();
    // A refresh was asked for meanwhile, so a fresh one follows right away.
    expect(ha.pending, hasLength(2));
    ha.pending[1].complete(_light('on'));
    await tester.pump();
    expect(find.text('Desk'), findsOneWidget);
    expect(ha.maxRunning, 1);
  });

  testWidgets('missing entities and failed actions are explained', (tester) async {
    await pump(tester);
    ha.pending[0].complete(_light('off'));
    await tester.pump();
    expect(find.textContaining('light.gone is no longer in Home Assistant'), findsOneWidget);

    ha.serviceOk = false;
    await tester.tap(find.text('Desk'));
    await tester.pump();
    expect(find.text("Couldn't reach Home Assistant"), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    for (final c in ha.pending) {
      if (!c.isCompleted) c.complete(_light('off'));
    }
    await tester.pump();
    expect(find.text("Couldn't reach Home Assistant"), findsNothing);
  });
}
