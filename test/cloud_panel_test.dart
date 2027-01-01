import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/cloud_sync.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/app_links.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/cloud_panel.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _PkceStorage extends GotrueAsyncStorage {
  final values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async => values.remove(key);
}

void main() {
  test('the last sync reads as a day and a local time', () {
    tzdata.initializeTimeZones();
    final jakarta = tz.getLocation('Asia/Jakarta');
    const words = DefaultMaterialLocalizations();
    final now = DateTime.utc(2026, 12, 15, 11);
    String label(DateTime at, {bool h24 = false}) => lastSyncLabel(
      at,
      now: now,
      location: jakarta,
      localizations: words,
      alwaysUse24HourFormat: h24,
    );
    expect(
      label(DateTime.utc(2026, 12, 15, 11, 32)),
      'Last synced today at 6:32 PM',
    );
    expect(
      label(DateTime.utc(2026, 12, 14, 18)),
      'Last synced today at 1:00 AM',
    );
    expect(
      label(DateTime.utc(2026, 12, 14, 16, 5)),
      'Last synced Dec 14 at 11:05 PM',
    );
    expect(
      label(DateTime.utc(2026, 12, 14, 16, 5), h24: true),
      'Last synced Dec 14 at 23:05',
    );
  });

  test('a fast clock reads as rounded minutes, hours or days', () {
    for (final (ahead, words) in [
      (const Duration(minutes: 5, seconds: 1), '5 minutes'),
      (const Duration(minutes: 54, seconds: 59), '55 minutes'),
      (const Duration(minutes: 59, seconds: 58), '1 hour'),
      (const Duration(hours: 2, minutes: 10), '2 hours'),
      (const Duration(hours: 47, minutes: 40), '2 days'),
    ]) {
      expect(
        clockAheadLabel(ahead),
        "This device's clock is about $words fast",
      );
    }
  });

  test('a saved edit is named for what it changed', () {
    SharedChange change(String kind, String id, [Map<String, dynamic>? v]) =>
        SharedChange(
          kind: kind,
          id: id,
          mutationId: 'm',
          baseRevision: 1,
          value: v,
        );
    expect(conflictTitle(change('setting', 'focus_hours')), 'Lock hours');
    expect(conflictTitle(change('setting', 'timezone')), 'Account timezone');
    expect(conflictTitle(change('setting', 'strict_mode')), 'Strict mode');
    expect(conflictTitle(change('rule', 'r', {'name': 'Games'})), 'Games');
    expect(conflictTitle(change('rule', 'r')), 'Deleted rule');
  });

  test('a Lock hours conflict lists weekly, one-off and skipped blocks', () {
    const weekly = {
      'weekdays': [1, 3],
      'start_minute': 540,
      'end_minute': 1020,
    };
    expect(
      conflictDetails('setting', {
        'schedules': [weekly],
        'events': [
          {'date': '2027-01-05', 'start_minute': 1320, 'end_minute': 420},
        ],
        'skips': [
          {'date': '2027-01-06', 'start_minute': 540, 'end_minute': 1020},
        ],
      }),
      'Lock hours:\n'
      'Every week:\nMon, Wed 09:00-17:00\n'
      'One-off:\nTue 2027-01-05 22:00-07:00\n'
      'Skipped:\nWed 2027-01-06 09:00-17:00',
    );
    expect(
      conflictDetails('setting', {
        'schedules': [weekly],
      }),
      'Lock hours:\nEvery week:\nMon, Wed 09:00-17:00',
    );
    expect(
      conflictDetails('setting', {
        'schedules': <Object>[],
        'saved': [weekly],
      }),
      'Lock hours: Off',
    );
  });

  testWidgets('signup and resend request the public confirmation destination', (
    tester,
  ) async {
    tzdata.initializeTimeZones();
    final requests = <http.Request>[];
    final network = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/signup')) {
        return http.Response(
          jsonEncode({
            'id': '11111111-1111-4111-8111-111111111111',
            'aud': 'authenticated',
            'email': 'fixture@example.test',
            'created_at': '2026-11-14T00:00:00Z',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            // Registered, but not confirmed yet.
            'identities': [
              {
                'id': '11111111-1111-4111-8111-111111111111',
                'user_id': '11111111-1111-4111-8111-111111111111',
                'provider': 'email',
              },
            ],
          }),
          200,
        );
      }
      expect(request.url.path, endsWith('/resend'));
      return http.Response('{}', 200);
    });
    late final SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        httpClient: network,
        authOptions: AuthClientOptions(
          autoRefreshToken: false,
          pkceAsyncStorage: _PkceStorage(),
        ),
      );
    });
    final store = LocalStore.memory();
    final controller = AppController(store: store, tracker: NativeTracker());
    await controller.initialize(poll: false);
    final cloud = CloudSync(client: client, store: store);
    addTearDown(() async {
      await cloud.close();
      controller.dispose();
      await tester.runAsync(client.dispose);
      await store.close();
      network.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudPanel(
              controller: controller,
              cloud: cloud,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'fixture@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'fixture-password',
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Check your email'),
      findsOneWidget,
      reason: tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((text) => text.data)
          .join('\n'),
    );
    expect(find.text('Forgot password?'), findsOneWidget);
    await tester.ensureVisible(find.text('Resend confirmation email'));
    await tester.tap(find.text('Resend confirmation email'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirmation email requested'), findsOneWidget);
    expect(requests, hasLength(2));
    for (final request in requests) {
      expect(
        request.url.queryParameters['redirect_to'],
        AppLinks.confirmation.toString(),
      );
      expect(jsonDecode(request.body)['email'], 'fixture@example.test');
    }
    expect(await store.setting('cloud_owner'), isNull);
    expect(client.auth.currentSession, isNull);
  });

  Future<CloudSync> openSignedOut(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) answer,
  ) async {
    tzdata.initializeTimeZones();
    final network = MockClient(answer);
    late final SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        httpClient: network,
        authOptions: AuthClientOptions(
          autoRefreshToken: false,
          pkceAsyncStorage: _PkceStorage(),
        ),
      );
    });
    final store = LocalStore.memory();
    final controller = AppController(store: store, tracker: NativeTracker());
    await controller.initialize(poll: false);
    final cloud = CloudSync(client: client, store: store);
    addTearDown(() async {
      await cloud.close();
      controller.dispose();
      await tester.runAsync(client.dispose);
      await store.close();
      network.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudPanel(
              controller: controller,
              cloud: cloud,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    return cloud;
  }

  Future<void> submit(
    WidgetTester tester,
    String button, {
    String password = 'fixture-password',
  }) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'fixture@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      password,
    );
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  List<String?> shown(WidgetTester tester) => tester
      .widgetList<SelectableText>(find.byType(SelectableText))
      .map((text) => text.data)
      .toList();

  http.Response refused(int status, String? code, String message) =>
      http.Response(
        jsonEncode({'code': ?code, 'message': message}),
        status,
        headers: {'x-supabase-api-version': '2024-01-01'},
      );

  const unreachable =
      'Could not reach the server, so check your connection and try again.';
  for (final (what, answer, sentence) in [
    (
      'a wrong password',
      () => refused(400, 'invalid_credentials', 'Invalid login credentials'),
      'Wrong email or password.',
    ),
    (
      'a wrong password without an error code',
      () => refused(400, null, 'Invalid login credentials'),
      'Wrong email or password.',
    ),
    (
      'an unconfirmed email',
      () => refused(400, 'email_not_confirmed', 'Email not confirmed'),
      'This email is not confirmed yet, so open the link we sent you first.',
    ),
    (
      'too many tries',
      () => refused(429, 'over_request_rate_limit', 'Request rate limit'),
      'Too many tries, so wait a few minutes and try again.',
    ),
    (
      'too many tries without an error code',
      () => refused(429, null, 'Too many requests'),
      'Too many tries, so wait a few minutes and try again.',
    ),
    (
      'no connection',
      () => throw http.ClientException('Failed host lookup: fixture'),
      unreachable,
    ),
    ('a gateway timeout', () => http.Response('', 504), unreachable),
    (
      'a server problem',
      () => http.Response('<html>oops</html>', 500),
      'Something went wrong, so try again later (code 500).',
    ),
    (
      'an unknown refusal',
      () => refused(403, 'user_banned', 'User is banned'),
      'Something went wrong, so try again later (code user_banned).',
    ),
    (
      "a network's own sign-in page",
      () => http.Response('<html>Welcome to our wifi</html>', 200),
      unreachable,
    ),
    (
      'a refusal that says nothing',
      () => http.Response('<html>Forbidden</html>', 403),
      'Something went wrong, so try again later.',
    ),
  ]) {
    testWidgets('signing in with $what says so in one sentence', (
      tester,
    ) async {
      await openSignedOut(tester, (_) async => answer());
      await submit(tester, 'Sign in');
      expect(shown(tester), [sentence]);
    });
  }

  testWidgets('a password the server refuses says so in one sentence', (
    tester,
  ) async {
    var answer = refused(422, 'weak_password', 'Password is known to be weak');
    await openSignedOut(tester, (_) async => answer);
    const sentence =
        'The server did not accept this password, so choose a different one.';
    await submit(tester, 'Create account');
    expect(shown(tester), [sentence]);
    answer = refused(
      400,
      'validation_failed',
      'Password cannot be longer than 72 characters',
    );
    await submit(tester, 'Create account', password: 'long' * 20);
    expect(shown(tester), [sentence]);
  });

  testWidgets("the app's own sentences appear as written", (tester) async {
    await openSignedOut(tester, (_) async => http.Response('{}', 200));
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['Enter an email and password.']);
    await submit(tester, 'Create account', password: 'short');
    expect(shown(tester), ['Use at least 8 characters.']);
  });

  testWidgets('an address with an account is told to sign in instead', (
    tester,
  ) async {
    var answer = http.Response(
      jsonEncode({
        'id': '11111111-1111-4111-8111-111111111111',
        'aud': 'authenticated',
        'email': 'fixture@example.test',
        'created_at': '2026-11-14T00:00:00Z',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
        'identities': <Object>[],
      }),
      200,
    );
    await openSignedOut(tester, (_) async => answer);
    const sentence =
        'This address already has an account, so sign in or reset the password.';
    await submit(tester, 'Create account');
    expect(shown(tester), [sentence]);
    answer = refused(422, 'user_already_exists', 'User already registered');
    await submit(tester, 'Create account');
    expect(shown(tester), [sentence]);
  });

  testWidgets('a sync problem is one plain sentence too', (tester) async {
    final cloud = await openSignedOut(
      tester,
      (_) async => http.Response('{}', 200),
    );
    for (final (error, sentence) in [
      (
        'ClientException with SocketException: Failed host lookup: '
            "'fixture.supabase.co', uri=https://fixture.supabase.co/rest",
        unreachable,
      ),
      (
        'TimeoutException after 0:00:20.000000: Future not completed',
        unreachable,
      ),
      (
        'AuthRetryableFetchException(message: SocketException: offline, '
            'statusCode: null)',
        unreachable,
      ),
      (
        'PostgrestException(message: permission denied for table devices, '
            'code: 42501, details: Forbidden, hint: null)',
        'Something went wrong, so try again later (code 42501).',
      ),
      (
        "FormatException: Unexpected character (at character 1)\n<html>\n^\n",
        'Something went wrong, so try again later.',
      ),
      ('Bad state: No element', 'Something went wrong, so try again later.'),
      (
        'Bad state: This local database belongs to a different account. '
            'Do not upload it to another user.',
        'This local database belongs to a different account. '
            'Do not upload it to another user.',
      ),
    ]) {
      cloud.lastError = error;
      await submit(tester, 'Sign in', password: '');
      expect(
        shown(tester).first,
        'Sync problem: $sentence Your data is safe on this device.',
      );
    }
  });

  testWidgets(
    'deleting an account asks first, deletes on the server, then resets',
    (tester) async {
      tzdata.initializeTimeZones();
      final rpcs = <String>[];
      var failDelete = true;
      final network = MockClient((request) async {
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'fixture-refresh',
              'user': {
                'id': '11111111-1111-4111-8111-111111111111',
                'aud': 'authenticated',
                'email': 'fixture@example.test',
                'created_at': '2026-11-14T00:00:00Z',
                'app_metadata': <String, Object>{},
                'user_metadata': <String, Object>{},
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/rpc/delete_account')) {
          rpcs.add(request.headers['Authorization'] ?? '');
          return failDelete
              ? http.Response('{"message":"offline"}', 503, request: request)
              : http.Response('', 204, request: request);
        }
        return http.Response('{}', 200);
      });
      late final SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://fixture.supabase.co',
          'public-test-key',
          httpClient: network,
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _PkceStorage(),
          ),
        );
        await client.auth.signInWithPassword(
          email: 'fixture@example.test',
          password: 'fixture-password',
        );
      });
      final store = LocalStore.memory();
      final controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      final cloud = CloudSync(client: client, store: store);
      var resets = 0;
      addTearDown(() async {
        await cloud.close();
        controller.dispose();
        await tester.runAsync(client.dispose);
        await store.close();
        network.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CloudPanel(
                controller: controller,
                cloud: cloud,
                onChanged: () {},
                resetDevice: () async => resets++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rpcs, isEmpty);

      // A failed delete keeps this device as it is.
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account').last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(rpcs, hasLength(1));
      expect(resets, 0);

      failDelete = false;
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account').last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(rpcs, ['Bearer fixture-access', 'Bearer fixture-access']);
      expect(
        resets,
        1,
        reason: tester
            .widgetList<SelectableText>(find.byType(SelectableText))
            .map((text) => text.data)
            .join('\n'),
      );
    },
  );

  testWidgets(
    'signing out checks strict mode and the unlock pause, and ends only the '
    'sign-in here',
    (tester) async {
      tzdata.initializeTimeZones();
      final scopes = <String?>[];
      final network = MockClient((request) async {
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'fixture-refresh',
              'user': {
                'id': '11111111-1111-4111-8111-111111111111',
                'aud': 'authenticated',
                'email': 'fixture@example.test',
                'created_at': '2026-11-14T00:00:00Z',
                'app_metadata': <String, Object>{},
                'user_metadata': <String, Object>{},
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/logout')) {
          scopes.add(request.url.queryParameters['scope']);
          return http.Response('', 204, request: request);
        }
        return http.Response('{}', 200);
      });
      late final SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://fixture.supabase.co',
          'public-test-key',
          httpClient: network,
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _PkceStorage(),
          ),
        );
        await client.auth.signInWithPassword(
          email: 'fixture@example.test',
          password: 'fixture-password',
        );
      });
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);
      final cloud = CloudSync(client: client, store: store);
      addTearDown(() async {
        await cloud.close();
        controller.dispose();
        await tester.runAsync(client.dispose);
        await store.close();
        network.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CloudPanel(
                controller: controller,
                cloud: cloud,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      Future<void> signOut() async {
        await tester.tap(find.text('Sign out'));
        await tester.pump();
      }

      await signOut();
      await tester.pumpAndSettle();
      expect(
        find.text("Strict mode: you can't sign out during your focus session."),
        findsOneWidget,
      );
      final session = controller.session;
      controller.session = null;
      await signOut();
      await tester.pumpAndSettle();
      expect(
        find.text(
          "Strict mode: you can't sign out while no earned time is left.",
        ),
        findsOneWidget,
      );
      controller
        ..session = session
        ..strictMode = false;
      await controller.setUnlockPause(30);
      await signOut();
      expect(find.text('Why do you need this?'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();
      expect(client.auth.currentUser, isNotNull);
      expect(scopes, isEmpty);

      await signOut();
      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Switching accounts',
      );
      await tester.pump(const Duration(seconds: 30));
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(scopes, ['local']);
      expect(client.auth.currentUser, isNull);
      expect(controller.unlocks.first.what, 'sign out');
      expect(find.text('Sign in'), findsOneWidget);
    },
  );

  testWidgets(
    'deleting an account checks strict mode and unlock pause before calling the server',
    (tester) async {
      tzdata.initializeTimeZones();
      final rpcs = <String>[];
      final network = MockClient((request) async {
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'fixture-refresh',
              'user': {
                'id': '11111111-1111-4111-8111-111111111111',
                'aud': 'authenticated',
                'email': 'fixture@example.test',
                'created_at': '2026-11-14T00:00:00Z',
                'app_metadata': <String, Object>{},
                'user_metadata': <String, Object>{},
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/rpc/delete_account')) {
          rpcs.add('delete_account');
          return http.Response('', 204, request: request);
        }
        return http.Response('{}', 200);
      });
      late final SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://fixture.supabase.co',
          'public-test-key',
          httpClient: network,
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _PkceStorage(),
          ),
        );
        await client.auth.signInWithPassword(
          email: 'fixture@example.test',
          password: 'fixture-password',
        );
      });
      var now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);
      final cloud = CloudSync(client: client, store: store);
      var resets = 0;
      addTearDown(() async {
        await cloud.close();
        controller.dispose();
        await tester.runAsync(client.dispose);
        await store.close();
        network.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CloudPanel(
                controller: controller,
                cloud: cloud,
                onChanged: () {},
                resetDevice: () async => resets++,
              ),
            ),
          ),
        ),
      );

      // With only the earned time gone, strict mode and the pause hold too.
      final session = controller.session;
      controller.session = null;
      expect(controller.strictLock, isNull);
      expect(controller.outOfEarnedTime, isTrue);
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "Strict mode: you can't delete your account while no earned time is left.",
        ),
        findsOneWidget,
      );
      expect(find.text('Delete your account?'), findsNothing);
      controller.strictMode = false;
      await controller.setUnlockPause(30);
      await tester.tap(find.text('Delete account'));
      await tester.pump();
      expect(find.text('Why do you need this?'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();
      expect(find.text('Delete your account?'), findsNothing);
      expect(rpcs, isEmpty);
      await controller.recordUnlock('shorten the unlock pause', 'Test');
      await controller.setUnlockPause(0);
      // The pause just passed allows changes for two minutes.
      now = now.add(const Duration(minutes: 2));
      controller.strictMode = true;
      controller.session = session;

      // Strict mode blocks account deletion before touching the server.
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Strict mode'), findsOneWidget);
      expect(rpcs, isEmpty);
      expect(resets, 0);

      // With unlock pause instead of strict mode, cancelling keeps the account.
      controller.strictMode = false;
      await controller.setUnlockPause(30);
      await tester.tap(find.text('Delete account'));
      await tester.pump();
      expect(find.text('Why do you need this?'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();
      expect(rpcs, isEmpty);
      expect(resets, 0);

      // Passing the pause unlocks the confirmation and deletes cleanly.
      await tester.tap(find.text('Delete account'));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Switching accounts',
      );
      await tester.pump(const Duration(seconds: 30));
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pumpAndSettle();
      expect(find.text('Delete your account?'), findsOneWidget);
      await tester.tap(find.text('Delete account').last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(rpcs, ['delete_account']);
      expect(resets, 1);
    },
  );

  testWidgets(
    'applying a saved offline conflict checks strict mode and unlock pause',
    (tester) async {
      tzdata.initializeTimeZones();
      final network = MockClient((request) async {
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'fixture-refresh',
              'user': {
                'id': '11111111-1111-4111-8111-111111111111',
                'aud': 'authenticated',
                'email': 'fixture@example.test',
                'created_at': '2026-11-14T00:00:00Z',
                'app_metadata': <String, Object>{},
                'user_metadata': <String, Object>{},
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      late final SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://fixture.supabase.co',
          'public-test-key',
          httpClient: network,
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _PkceStorage(),
          ),
        );
        await client.auth.signInWithPassword(
          email: 'fixture@example.test',
          password: 'fixture-password',
        );
      });
      final now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      final shared = SharedState(store, clock: () => now);
      await shared.queue('rule', 'games', {
        'id': 'games',
        'name': 'Games',
        'sources': ['web:game.test'],
        'daily_minutes': 90,
        'schedules': [],
      });
      final pending = (await shared.pending()).single;
      await shared.accept(
        pending,
        applied: false,
        record: {
          'kind': 'rule',
          'id': 'games',
          'revision': 2,
          'value': {
            'id': 'games',
            'name': 'Games',
            'sources': ['web:game.test'],
            'daily_minutes': 15,
            'schedules': [],
          },
        },
      );
      await controller.reloadSharedState();
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);
      final cloud = CloudSync(client: client, store: store);
      cloud.conflicts = await shared.conflicts();
      addTearDown(() async {
        await cloud.close();
        controller.dispose();
        await tester.runAsync(client.dispose);
        await store.close();
        network.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CloudPanel(
                controller: controller,
                cloud: cloud,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved edit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Strict mode'), findsOneWidget);
      expect(cloud.conflicts, hasLength(1));
      expect(controller.rules.single.dailyMinutes, 15);

      // Without strict mode or a block, but with no earned minutes left, the
      // unlock pause asks first.
      controller.strictMode = false;
      controller.session = null;
      await store.saveSetting('cloud_owner', client.auth.currentUser!.id);
      await controller.setUnlockPause(30);
      expect(controller.blockingNow, isNull);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved edit'));
      await tester.pumpAndSettle();
      expect(find.text('Why do you need this?'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Agreed with a friend',
      );
      await tester.pump(const Duration(seconds: 30));
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pumpAndSettle();
      expect(cloud.conflicts, isEmpty);
    },
  );

  testWidgets('a conflict names both daily limits and keeps the weekend one', (
    tester,
  ) async {
    tzdata.initializeTimeZones();
    final network = MockClient((request) async {
      if (request.url.path.endsWith('/token')) {
        return http.Response(
          jsonEncode({
            'access_token': 'fixture-access',
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'fixture-refresh',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'aud': 'authenticated',
              'email': 'fixture@example.test',
              'created_at': '2026-11-14T00:00:00Z',
              'app_metadata': <String, Object>{},
              'user_metadata': <String, Object>{},
            },
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });
    late final SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        httpClient: network,
        authOptions: AuthClientOptions(
          autoRefreshToken: false,
          pkceAsyncStorage: _PkceStorage(),
        ),
      );
      await client.auth.signInWithPassword(
        email: 'fixture@example.test',
        password: 'fixture-password',
      );
    });
    final now = DateTime.utc(2026, 11, 10, 10);
    final store = LocalStore.memory();
    await store.saveSetting(
      'cloud_owner',
      '11111111-1111-4111-8111-111111111111',
    );
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    final shared = SharedState(store, clock: () => now);
    await shared.queue('rule', 'games', {
      'id': 'games',
      'name': 'Games',
      'sources': ['web:game.test'],
      'daily_minutes': 30,
      'weekend_minutes': 120,
      'schedules': [],
    });
    final pending = (await shared.pending()).single;
    await shared.accept(
      pending,
      applied: false,
      record: {
        'kind': 'rule',
        'id': 'games',
        'revision': 2,
        'value': {
          'id': 'games',
          'name': 'Games',
          'sources': ['web:game.test'],
          'daily_minutes': 15,
          'schedules': [],
        },
      },
    );
    await controller.reloadSharedState();
    final cloud = CloudSync(client: client, store: store);
    cloud.conflicts = await shared.conflicts();
    addTearDown(() async {
      await cloud.close();
      controller.dispose();
      await tester.runAsync(client.dispose);
      await store.close();
      network.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudPanel(
              controller: controller,
              cloud: cloud,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Daily budget: 30 min (120 min on weekends)\n'),
      findsOneWidget,
    );
    expect(find.textContaining('Daily budget: 15 min\n'), findsOneWidget);
    expect(controller.rules.single.weekendMinutes, isNull);
    await tester.tap(find.text('Use saved edit'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(cloud.conflicts, isEmpty);
    expect(controller.rules.single.dailyMinutes, 30);
    expect(controller.rules.single.weekendMinutes, 120);
  });

  testWidgets(
    'a saved offline edit waits until there is earned time in strict mode',
    (tester) async {
      tzdata.initializeTimeZones();
      final network = MockClient((request) async {
        if (request.url.path.endsWith('/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'token_type': 'bearer',
              'expires_in': 3600,
              'refresh_token': 'fixture-refresh',
              'user': {
                'id': '11111111-1111-4111-8111-111111111111',
                'aud': 'authenticated',
                'email': 'fixture@example.test',
                'created_at': '2026-11-14T00:00:00Z',
                'app_metadata': <String, Object>{},
                'user_metadata': <String, Object>{},
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      late final SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://fixture.supabase.co',
          'public-test-key',
          httpClient: network,
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _PkceStorage(),
          ),
        );
        await client.auth.signInWithPassword(
          email: 'fixture@example.test',
          password: 'fixture-password',
        );
      });
      final now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      await store.saveSetting(
        'cloud_owner',
        '11111111-1111-4111-8111-111111111111',
      );
      final controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      final shared = SharedState(store, clock: () => now);
      await shared.queue('rule', 'games', {
        'id': 'games',
        'name': 'Games',
        'sources': ['web:game.test'],
        'daily_minutes': 90,
        'schedules': [],
      });
      final pending = (await shared.pending()).single;
      await shared.accept(
        pending,
        applied: false,
        record: {
          'kind': 'rule',
          'id': 'games',
          'revision': 2,
          'value': {
            'id': 'games',
            'name': 'Games',
            'sources': ['web:game.test'],
            'daily_minutes': 15,
            'schedules': [],
          },
        },
      );
      await controller.reloadSharedState();
      await controller.setStrictMode(true);
      expect(controller.strictLock, isNull);
      expect(controller.earnedLock, 'while no earned time is left');
      final cloud = CloudSync(client: client, store: store);
      cloud.conflicts = await shared.conflicts();
      addTearDown(() async {
        await cloud.close();
        controller.dispose();
        await tester.runAsync(client.dispose);
        await store.close();
        network.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CloudPanel(
                controller: controller,
                cloud: cloud,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved edit'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Strict mode: you can\'t apply an offline edit while no earned time is left.',
        ),
        findsOneWidget,
      );
      expect(cloud.conflicts, hasLength(1));
      expect(controller.rules.single.dailyMinutes, 15);

      controller.history = [
        FocusSession(
          id: 'earlier',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 9),
        ),
      ];
      expect(controller.earnedLock, isNull);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved edit'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Strict mode'), findsNothing);
      expect(cloud.conflicts, isEmpty);
      expect(controller.rules.single.dailyMinutes, 90);
    },
  );

  testWidgets('a sign-in to another account is ended even when the panel is '
      'gone before the answer', (tester) async {
    tzdata.initializeTimeZones();
    final asked = Completer<void>();
    final answer = Completer<void>();
    final paths = <String>[];
    final network = MockClient((request) async {
      paths.add(request.url.path);
      if (!request.url.path.endsWith('/token')) {
        return http.Response('{}', 200);
      }
      asked.complete();
      await answer.future;
      return http.Response(
        jsonEncode({
          'access_token': 'fixture-access',
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'fixture-refresh',
          'user': {
            'id': '22222222-2222-4222-8222-222222222222',
            'aud': 'authenticated',
            'email': 'other@example.test',
            'created_at': '2026-11-14T00:00:00Z',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
          },
        }),
        200,
      );
    });
    late final SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        httpClient: network,
        authOptions: AuthClientOptions(
          autoRefreshToken: false,
          pkceAsyncStorage: _PkceStorage(),
        ),
      );
    });
    final store = LocalStore.memory();
    await store.saveSetting(
      'cloud_owner',
      '11111111-1111-4111-8111-111111111111',
    );
    final controller = AppController(store: store, tracker: NativeTracker());
    await controller.initialize(poll: false);
    final cloud = CloudSync(client: client, store: store);
    addTearDown(() async {
      await cloud.close();
      controller.dispose();
      await tester.runAsync(client.dispose);
      await store.close();
      network.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudPanel(
              controller: controller,
              cloud: cloud,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), 'other@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'their-password');
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(asked.isCompleted, isTrue);
    await tester.pumpWidget(const SizedBox());
    answer.complete();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
    expect(client.auth.currentUser, isNull);
    expect(paths.last, endsWith('/logout'));
  });
}
