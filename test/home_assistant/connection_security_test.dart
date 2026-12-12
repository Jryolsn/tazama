import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flauncher/home_assistant/dashboard.dart';
import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flauncher/home_assistant/notices.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Mem extends FlutterSecureStorage {
  final Map<String, String> v;
  final bool failRead;
  _Mem([Map<String, String>? initial, this.failRead = false]) : v = {...?initial};

  @override
  Future<String?> read({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions,
      WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (failRead) throw PlatformExceptionLike();
    return v[key];
  }

  @override
  Future<void> write({required String key, required String? value, AppleOptions? iOptions, AndroidOptions? aOptions,
      LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (value == null) {
      v.remove(key);
    } else {
      v[key] = value;
    }
  }

  @override
  Future<void> delete({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions,
      WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    v.remove(key);
  }
}

class PlatformExceptionLike implements Exception {}

/// Answers /api/config, and on the websocket runs [onMessage] for each client message.
Future<HttpServer> _server(void Function(WebSocket ws, Map<String, dynamic> msg) onMessage) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final ws = await WebSocketTransformer.upgrade(request);
      ws.add(jsonEncode({'type': 'auth_required'}));
      ws.listen((raw) => onMessage(ws, jsonDecode(raw as String) as Map<String, dynamic>));
    } else {
      request.response
        ..statusCode = 200
        ..write('{}');
      await request.response.close();
    }
  });
  return server;
}

void main() {
  group('normalizeUrl', () {
    test('bare host gets port 8123', () {
      expect(HomeAssistantService.normalizeUrl('homeassistant.local'), 'http://homeassistant.local:8123');
    });
    test('keeps an explicit port and drops the trailing slash', () {
      expect(HomeAssistantService.normalizeUrl('1.2.3.4:8123/'), 'http://1.2.3.4:8123');
    });
    test('drops a pasted dashboard path, query and fragment', () {
      expect(HomeAssistantService.normalizeUrl('https://x/lovelace/0?edit=1#a'), 'https://x');
      expect(HomeAssistantService.normalizeUrl('http://ha:8123/config'), 'http://ha:8123');
    });
    test('rejects addresses that cannot be parsed', () {
      expect(() => HomeAssistantService.normalizeUrl('x:81a'), throwsFormatException);
      expect(() => HomeAssistantService.normalizeUrl('http://[fe80::1'), throwsFormatException);
      expect(() => HomeAssistantService.normalizeUrl('ftp://x'), throwsFormatException);
    });
  });

  group('HomeAssistantService', () {
    test('an invalid address shows an error and keeps the old one', () async {
      SharedPreferences.setMockInitialValues({'home_assistant_url': 'http://old:8123'});
      final ha = HomeAssistantService(await SharedPreferences.getInstance(),
          secureStorage: _Mem(), clearWebStorage: () async {});
      await ha.setUrl('x:81a');
      expect(ha.error, 'That address is not valid');
      expect(ha.url, 'http://old:8123');
    });

    test('unreadable secure storage is reported', () async {
      SharedPreferences.setMockInitialValues({});
      final ha = HomeAssistantService(await SharedPreferences.getInstance(),
          secureStorage: _Mem(null, true), clearWebStorage: () async {});
      await ha.refreshConfig();
      expect(ha.hasToken, isFalse);
      expect(ha.error, contains('could not be read'));
    });

    test('disconnect and a new token clear the web view and bump the config revision', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var cleared = 0;
      final ha = HomeAssistantService(prefs, secureStorage: _Mem(), clearWebStorage: () async => cleared++);
      await Future<void>.delayed(Duration.zero); // let the initial load finish
      await ha.setToken('a');
      expect(cleared, 1);
      expect(prefs.getInt(HomeAssistantService.configRevKey), 1);
      await ha.setToken('a');
      expect(cleared, 1, reason: 'same token, nothing to clear');
      await ha.disconnect();
      expect(cleared, 2);
      expect(prefs.getInt(HomeAssistantService.configRevKey), 3);
    });

    test('errors are described in plain words', () {
      expect(HomeAssistantService.describeError(TimeoutException('x'), null), 'No answer from the server');
      expect(HomeAssistantService.describeError(const HandshakeException('x'), null), contains('certificate'));
      expect(
          HomeAssistantService.describeError(
              const SocketException("Failed host lookup: 'homeassistant.local'"), 'http://homeassistant.local:8123'),
          contains('Try the IP address'));
    });
  });

  group('notices', () {
    test('only real sensor changes give a notice', () {
      Map<String, dynamic> t(Object? from) => {
            'entity_id': 'binary_sensor.door',
            'from_state': from == null ? null : {'state': from},
            'to_state': {'entity_id': 'binary_sensor.door', 'state': 'on'},
          };
      expect(isRealSensorTrigger(t('off')), isTrue);
      expect(isRealSensorTrigger(t('unavailable')), isFalse);
      expect(isRealSensorTrigger(t('unknown')), isFalse);
      expect(isRealSensorTrigger(t(null)), isFalse);
      expect(isRealSensorTrigger(null), isFalse);
    });

    test('notice length is kept within 2-120 s', () {
      expect(noticeSeconds(100000, 8), 120);
      expect(noticeSeconds(0, 8), 2);
      expect(noticeSeconds('15', 8), 15);
      expect(noticeSeconds(null, 8), 8);
    });

    Future<HaNoticeListener> listener(HttpServer server) async {
      SharedPreferences.setMockInitialValues({
        'home_assistant_url': 'http://127.0.0.1:${server.port}',
        'ha_notices_enabled': true,
        'ha_notice_sensors': ['binary_sensor.door'],
      });
      final prefs = await SharedPreferences.getInstance();
      final ha = HomeAssistantService(prefs,
          secureStorage: _Mem({'home_assistant_token': 'bad'}), clearWebStorage: () async {});
      await ha.refreshConfig();
      return HaNoticeListener(ha, HaNoticeSettings(prefs), prefs);
    }

    test('a rejected token ends the session as authInvalid', () async {
      final server = await _server((ws, msg) {
        if (msg['type'] == 'auth') ws.add(jsonEncode({'type': 'auth_invalid', 'message': 'Invalid access token'}));
      });
      addTearDown(() => server.close(force: true));
      final outcome = await (await listener(server)).session();
      expect(outcome, HaSessionOutcome.authInvalid);
    });

    test('a failed subscription ends the session', () async {
      Map<String, dynamic>? trigger;
      final server = await _server((ws, msg) {
        if (msg['type'] == 'auth') ws.add(jsonEncode({'type': 'auth_ok'}));
        if (msg['type'] == 'subscribe_trigger') {
          trigger = msg['trigger'] as Map<String, dynamic>;
          ws.add(jsonEncode({
            'id': msg['id'],
            'type': 'result',
            'success': false,
            'error': {'message': 'Unauthorized'},
          }));
        }
      });
      addTearDown(() => server.close(force: true));
      final outcome = await (await listener(server)).session();
      expect(outcome, HaSessionOutcome.dropped);
      expect(trigger?['not_from'], ['unavailable', 'unknown']);
    });

    test('a server that never finishes the handshake times out', () async {
      final server = await _server((ws, msg) {});
      addTearDown(() => server.close(force: true));
      final outcome =
          await (await listener(server)).session(authTimeout: const Duration(milliseconds: 300));
      expect(outcome, HaSessionOutcome.dropped);
    });
  });

  test('dashboard only follows links on the Home Assistant server', () {
    final origin = Uri.parse('http://192.168.1.124');
    expect(isSameOrigin(origin, 'http://192.168.1.124/lovelace/0'), isTrue);
    expect(isSameOrigin(origin, 'http://192.168.1.124:80/x'), isTrue);
    expect(isSameOrigin(origin, 'about:blank'), isTrue);
    expect(isSameOrigin(origin, 'https://example.com/'), isFalse);
    expect(isSameOrigin(origin, 'http://192.168.1.124:8123/'), isFalse);
  });
}
