import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/data/cloud_sync.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/appearance.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _FakeWindows extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsStudyHotkey(bool enabled) async => false;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  void bindWindowsForeground(void Function()? onChanged) {}
  @override
  ForegroundApp? foreground() => null;
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => const {};
}

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('grindsetTheme caches light and dark ThemeData instances', () {
    expect(
      identical(grindsetTheme(Brightness.light), grindsetTheme(Brightness.light)),
      isTrue,
    );
    expect(
      identical(grindsetTheme(Brightness.dark), grindsetTheme(Brightness.dark)),
      isTrue,
    );
    expect(
      identical(grindsetTheme(Brightness.light), grindsetTheme(Brightness.dark)),
      isFalse,
    );
  });

  testWidgets('renaming this device works offline and updates Activity labels', (
    tester,
  ) async {
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _FakeWindows(),
      clock: () => DateTime.utc(2026, 11, 16, 12),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });

    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav-3')));
    await tester.pumpAndSettle();
    expect(find.text('This device'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('device-menu-self')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    // Blank submission shows validation error.
    await tester.enterText(
      find.byKey(const ValueKey('device-name-field')),
      '   ',
    );
    await tester.tap(find.byKey(const ValueKey('device-name-save')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a device name.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('device-name-field')),
      'Work PC',
    );
    await tester.tap(find.byKey(const ValueKey('device-name-save')));
    await tester.pumpAndSettle();

    expect(controller.deviceName, 'Work PC');
    expect(find.text('Work PC'), findsOneWidget);
    expect(find.text('This device · Windows'), findsOneWidget);

    // Activity page shows the renamed device name.
    await tester.tap(find.byKey(const ValueKey('nav-1')));
    await tester.pumpAndSettle();
    expect(find.text('Today on Work PC'), findsOneWidget);
  });

  testWidgets('renaming a remote device on Devices page calls rename_device RPC', (
    tester,
  ) async {
    final renamed = <Map<String, dynamic>>[];
    final network = MockClient((request) async {
      if (request.url.path == '/auth/v1/token') {
        String part(Object value) => base64Url
            .encode(utf8.encode(jsonEncode(value)))
            .replaceAll('=', '');
        final token =
            '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': '11111111-1111-4111-8111-111111111111', 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.sig';
        return http.Response(
          jsonEncode({
            'access_token': token,
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'ref',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'email': 'u@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'created_at': '2026-11-10T00:00:00Z',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/rest/v1/rpc/rename_device') {
        renamed.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
        return http.Response(
          '',
          204,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('[]', 200, headers: {'content-type': 'application/json'});
    });

    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _FakeWindows(),
      clock: () => DateTime.utc(2026, 11, 16, 12),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    final client = SupabaseClient(
      'https://fixture.supabase.co',
      'test-key',
      httpClient: network,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.signInWithPassword(
      email: 'u@example.test',
      password: 'password123',
    );
    final cloud = CloudSync(client: client, store: store)
      ..devices = [
        {
          'id': controller.deviceId,
          'label': 'Windows device',
          'last_seen_at': '2026-11-16T11:00:00Z',
        },
        {
          'id': 'phone',
          'label': 'Android device',
          'last_seen_at': '2026-11-16T11:00:00Z',
        },
      ];
    addTearDown(() async {
      controller.dispose();
      await cloud.close();
      await store.close();
      client.dispose();
    });

    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(GrindsetApp(controller: controller, cloud: cloud));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav-3')));
    await tester.pumpAndSettle();
    expect(find.text('Android device'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('device-menu-phone')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('device-name-field')),
      'Pixel 9',
    );
    await tester.tap(find.byKey(const ValueKey('device-name-save')));
    await tester.pumpAndSettle();

    expect(renamed.single, {'p_device_id': 'phone', 'p_label': 'Pixel 9'});
    expect(find.text('Pixel 9'), findsOneWidget);
  });

  testWidgets('removing a device waits for strict mode and the unlock pause', (
    tester,
  ) async {
    final removed = <Object?>[];
    final network = MockClient((request) async {
      if (request.url.path == '/auth/v1/token') {
        return http.Response(
          jsonEncode({
            'access_token': 'fixture-access',
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'ref',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'email': 'u@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'created_at': '2026-11-10T00:00:00Z',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/rest/v1/rpc/revoke_device') {
        removed.add((jsonDecode(request.body) as Map)['p_device_id']);
        return http.Response('', 204, request: request);
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _FakeWindows(),
      clock: () => DateTime.utc(2026, 11, 16, 12),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.setStrictMode(true);
    expect(controller.earnedLock, isNotNull);
    final client = SupabaseClient(
      'https://fixture.supabase.co',
      'test-key',
      httpClient: network,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.signInWithPassword(
      email: 'u@example.test',
      password: 'password123',
    );
    final cloud = CloudSync(client: client, store: store)
      ..devices = [
        {
          'id': 'phone',
          'label': 'Android device',
          'last_seen_at': '2026-11-16T11:00:00Z',
        },
      ];
    addTearDown(() async {
      controller.dispose();
      await cloud.close();
      await store.close();
      client.dispose();
    });
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GrindsetApp(controller: controller, cloud: cloud));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-3')));
    await tester.pumpAndSettle();
    Future<void> remove() async {
      await tester.tap(find.byKey(const ValueKey('device-menu-phone')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      // The pause counts down meanwhile, so this can't wait for it to settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await remove();
    expect(
      find.text(
        "Strict mode: you can't remove a device while no earned time is left.",
      ),
      findsOneWidget,
    );
    expect(removed, isEmpty);

    controller.strictMode = false;
    await controller.setUnlockPause(30);
    await remove();
    expect(find.text('Why do you need this?'), findsOneWidget);
    await tester.tap(find.text('Never mind'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(find.text('Android device'), findsOneWidget);

    await remove();
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'I sold that phone',
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.tap(find.byKey(const ValueKey('unlock-continue')));
    await tester.pumpAndSettle();
    expect(removed, ['phone']);
    expect(find.text('Android device'), findsNothing);
    expect(controller.unlocks.first.what, 'remove a device');
  });
}
