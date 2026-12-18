import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_profile.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/core/weekly_insights.dart';
import 'package:grindset/data/device_auth_storage.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/secure_auth_storage.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/browser_bridge.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/platform/site_logos.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _FakeAndroidTracker extends NativeTracker {
  _FakeAndroidTracker({this.blocking = false});
  bool blocking;
  List<String> front = const [];
  final List<String> shownBlocks = [];
  int hiddenBlocks = 0;

  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => true;
  @override
  Future<bool> hasAccess() async => true;
  @override
  Future<AndroidTrackingStatus> initializeAndroidTracking(bool enabled) async =>
      AndroidTrackingStatus(
        enabled: enabled,
        running: enabled,
        blockingEnabled: blocking,
      );
  @override
  Future<AndroidTrackingStatus> androidStatus() async => AndroidTrackingStatus(
    enabled: true,
    running: true,
    blockingEnabled: blocking,
  );
  @override
  Future<List<String>> androidForegroundSources() async => front;
  @override
  Future<String?> androidForegroundSource() async => front.firstOrNull;
  @override
  Future<void> setAndroidEarnedTitle(String? title) async {}
  @override
  Future<void> setAndroidStudy({
    required String? label,
    required String? source,
    required bool start,
  }) async {}
  @override
  Future<void> setAndroidStrictLock(bool locked) async {}
  @override
  Future<List<UsageInterval>> androidHistory(
    String deviceId,
    DateTime from,
    DateTime until,
  ) async => const [];
  @override
  Future<void> showAndroidBlock(
    String source,
    String message, {
    bool askAi = false,
    String? name,
    String? label,
    DateTime? from,
    DateTime? until,
  }) async {
    shownBlocks.add(source);
  }

  @override
  Future<void> hideAndroidBlock() async {
    hiddenBlocks++;
  }
}

class _MemoryLegacyStorage extends LocalStorage {
  String? value;
  bool removed = false;
  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => value != null;
  @override
  Future<String?> accessToken() async => value;
  @override
  Future<void> persistSession(String persistSessionString) async {
    value = persistSessionString;
  }

  @override
  Future<void> removePersistedSession() async {
    removed = true;
    value = null;
  }
}

class _ThrowingSecureStorage extends FlutterSecureStorage {
  const _ThrowingSecureStorage();
  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw StateError('Keystore unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  test('PausedFocus rejects zero or negative durations and blockSpan handles null session', () async {
    expect(
      () => PausedFocus(id: 'a', label: 'Deep work', left: Duration.zero),
      throwsArgumentError,
    );
    expect(
      () =>
          PausedFocus.fromJson({'id': 'a', 'label': 'Deep work', 'left_ms': 0}),
      throwsArgumentError,
    );

    final store = LocalStore.memory();
    var now = DateTime.utc(2026, 12, 18, 10);
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(id: 'r1', name: 'Video', sources: ['web:video.test']),
    );
    controller.pausedFocus = PausedFocus(
      id: 'p1',
      label: 'Deep work',
      left: const Duration(minutes: 10),
    );
    controller.session = null;
    expect(
      controller.restrictionForSource('web:video.test'),
      'Focus session in progress',
    );
    expect(controller.blockSpan('web:video.test'), isNull);
    controller.dispose();
    await store.close();
  });

  test(
    'paused focus state syncs across devices and keeps strict lock active',
    () async {
      final storeA = LocalStore.memory();
      final storeB = LocalStore.memory();
      var now = DateTime.utc(2026, 12, 18, 10);
      final a = AppController(
        store: storeA,
        tracker: NativeTracker(),
        clock: () => now,
      );
      final b = AppController(
        store: storeB,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await a.initialize(poll: false);
      await b.initialize(poll: false);
      await a.setStrictMode(true);
      await b.setStrictMode(true);
      await a.saveRule(
        ActivityRule(id: 'r1', name: 'Games', sources: ['web:game.test']),
      );
      await b.saveRule(
        ActivityRule(id: 'r1', name: 'Games', sources: ['web:game.test']),
      );

      await a.startSession(const Duration(minutes: 25), SessionPhase.focus);
      now = now.add(const Duration(minutes: 5));
      await a.pauseSession();

      final pendingFocus = (await a.sharedState.pending(focusOnly: true))
          .single;
      expect(
        pendingFocus.value?['paused_left_ms'],
        const Duration(minutes: 20).inMilliseconds,
      );

      await b.sharedState.receive({
        'kind': 'focus',
        'id': 'active',
        'revision': 1,
        'value': pendingFocus.value,
      });
      await b.reloadSharedState();

      expect(b.pausedFocus?.left, const Duration(minutes: 20));
      expect(b.focusing, isTrue);
      expect(b.strictLock, 'during your focus session');
      expect(
        b.restrictionForSource('web:game.test'),
        'Focus session in progress',
      );

      a.dispose();
      b.dispose();
      await storeA.close();
      await storeB.close();
    },
  );

  test('retroactive markStudy is blocked by strict mode', () async {
    final store = LocalStore.memory();
    var now = DateTime.utc(2026, 12, 18, 10, 30);
    final c = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await c.initialize(poll: false);
    await c.saveRule(
      ActivityRule(
        id: 'yt',
        name: 'YouTube',
        sources: ['web:youtube.com'],
        dailyMinutes: 10,
      ),
    );
    await store.putUsage(
      UsageInterval(
        id: 'u1',
        deviceId: c.deviceId,
        source: 'web:youtube.com',
        start: DateTime.utc(2026, 12, 18, 10, 0),
        end: DateTime.utc(2026, 12, 18, 10, 15),
      ),
    );
    await c.reloadUsage();
    await c.setStrictMode(true);
    expect(c.strictLock, 'while a daily limit is reached');

    await expectLater(
      c.markStudy(
        'web:youtube.com',
        DateTime.utc(2026, 12, 18, 10, 0),
        DateTime.utc(2026, 12, 18, 10, 15),
      ),
      throwsA(isA<StrictModeLocked>()),
    );
    c.dispose();
    await store.close();
  });

  test(
    'focus profiles recompute earned-time gating from the new focus state',
    () async {
      final store = LocalStore.memory();
      final now = DateTime.utc(2026, 12, 18, 10);
      final c = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await c.initialize(poll: false);
      final rule = ActivityRule(
        id: 'games',
        name: 'Games',
        sources: ['web:game.test'],
        focusBlock: true,
      );
      await c.saveRule(rule);
      await c.saveRule(
        ActivityRule(
          id: 'other',
          name: 'Other',
          sources: ['web:other.test'],
          focusBlock: true,
        ),
      );
      expect(SharedState.sharedRule(rule)['earned_block'], isTrue);

      await c.saveFocusProfile(
        FocusProfile(id: 'light', name: 'Light', ruleIds: const {'other'}),
      );
      await c.applyFocusProfile('light');
      final games = c.rules.firstWhere((r) => r.id == 'games');
      expect(games.focusBlock, isFalse);
      expect(games.gatesEarnedTime, isFalse);
      expect(c.restrictionForSource('web:game.test'), isNull);
      final other = c.rules.firstWhere((r) => r.id == 'other');
      expect(other.gatesEarnedTime, isTrue);
      expect(
        c.restrictionForSource('web:other.test'),
        AppController.noEarnedTime,
      );
      c.dispose();
      await store.close();
    },
  );

  test(
    'LocalStore anchors 8-day pruning so a future-clock pass cannot wipe today',
    () async {
      final store = LocalStore.memory();
      final today = DateTime.utc(2026, 12, 18, 10);
      await store.putAiPasses(
        [
          AiPass(
            id: 'today',
            deviceId: 'd1',
            source: 'web:example.com',
            start: today,
            end: today.add(const Duration(minutes: 5)),
          ),
        ],
        pending: false,
        now: today,
      );
      await store.putAiPasses(
        [
          AiPass(
            id: 'skewed',
            deviceId: 'd2',
            source: 'web:example.com',
            start: today.add(const Duration(days: 30)),
            end: today.add(const Duration(days: 30, minutes: 5)),
          ),
        ],
        pending: false,
        now: today,
      );
      final ids = (await store.aiPasses()).map((p) => p.id).toSet();
      expect(ids, contains('today'));
      await store.close();
    },
  );

  test('DeviceAuthStorage seals accessToken and SecureAuthStorage removes legacy on error', () async {
    final legacy = _MemoryLegacyStorage()..value = 'old-session';
    final secure = SecureAuthStorage(
      key: 'k',
      legacy: legacy,
      secure: const _ThrowingSecureStorage(),
    );
    await expectLater(secure.removePersistedSession(), throwsStateError);
    expect(legacy.removed, isTrue);

    final legacy2 = _MemoryLegacyStorage()..value = 'token';
    final storage = DeviceAuthStorage(legacy2);
    expect(await storage.accessToken(), 'token');
    await storage.clearForReset();
    expect(await storage.accessToken(), isNull);
    expect(await storage.hasAccessToken(), isFalse);
  });

  test('WeeklyInsights excludes study periods from daily budgets', () {
    final loc = tz.getLocation('UTC');
    final now = DateTime.utc(2026, 12, 18, 12);
    final rule = ActivityRule(
      id: 'yt',
      name: 'YouTube',
      sources: ['web:youtube.com'],
      dailyMinutes: 10,
    );
    final insights = WeeklyInsights(
      intervals: [
        UsageInterval(
          id: 'u1',
          deviceId: 'd1',
          source: 'web:youtube.com',
          start: DateTime.utc(2026, 12, 18, 10, 0),
          end: DateTime.utc(2026, 12, 18, 10, 20),
        ),
      ],
      rules: [rule],
      deviceId: 'd1',
      now: now,
      location: loc,
      study: [
        StudyPeriod(
          id: 's1',
          deviceId: 'd1',
          source: 'web:youtube.com',
          start: DateTime.utc(2026, 12, 18, 10, 0),
          end: DateTime.utc(2026, 12, 18, 10, 15),
        ),
      ],
    );
    expect(insights.days.last.budgetsReached, isEmpty);
    expect(insights.days.last.budgetOverruns, isEmpty);
  });

  test('SiteLogos refuses non-public hosts without network access', () async {
    final temp = await Directory.systemTemp.createTemp('grindset-logos-test-');
    addTearDown(() => temp.delete(recursive: true));
    final logos = SiteLogos(temp);
    expect(await logos.load('localhost'), isNull);
    expect(await logos.load('127.0.0.1'), isNull);
    expect(await logos.load('printer.local'), isNull);
    expect(temp.listSync(), isEmpty);
  });

  test(
    'Gecko forks belong to Whole browser and BrowserBridge isolates instances',
    () async {
      expect(serviceFor('windows:librewolf.exe')?.category, 'Whole browser');
      expect(serviceFor('windows:floorp.exe')?.category, 'Whole browser');
      expect(serviceFor('windows:waterfox.exe')?.category, 'Whole browser');

      HttpOverrides.global = null;
      final store = LocalStore.memory();
      var now = DateTime.utc(2026, 12, 18, 10);
      final bridge = BrowserBridge(
        store: store,
        now: () => now,
        trackingEnabled: () => true,
        restrictions: () => {'enabled': true, 'blocked': []},
      );
      await bridge.start(port: 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await bridge.close();
        await store.close();
      });

      Future<(int, Map<String, dynamic>)> post(
        String path,
        Map<String, Object?> body, {
        String? token,
      }) async {
        final req = await client.postUrl(
          Uri.parse('http://127.0.0.1:${bridge.port}$path'),
        );
        req.headers.set(
          'Origin',
          'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        );
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
        final res = await req.close();
        return (
          res.statusCode,
          jsonDecode(await utf8.decoder.bind(res).join())
              as Map<String, dynamic>,
        );
      }

      final paired = await post('/v1/pair', {'code': bridge.beginPairing()});
      final token = paired.$2['token'] as String;

      // Profile 1 focused on youtube.com; Profile 2 blur with same Origin must not clobber it.
      expect(
        (await post('/v1/heartbeat', {
          'browser': 'chrome',
          'domain': 'youtube.com',
          'focused': true,
          'mediaPlaying': true,
          'instance': 'profile-1',
        }, token: token)).$1,
        200,
      );
      final firstBeat = bridge.lastHeartbeat('windows:chrome.exe');
      now = now.add(const Duration(seconds: 5));
      expect(
        (await post('/v1/heartbeat', {
          'browser': 'chrome',
          'domain': null,
          'focused': false,
          'mediaPlaying': false,
          'instance': 'profile-2',
        }, token: token)).$1,
        200,
      );
      expect(
        bridge.observationFor('windows:chrome.exe')?.source,
        'web:youtube.com',
      );
      expect(bridge.lastHeartbeat('windows:chrome.exe'), firstBeat);
    },
  );

  test('Android split-screen blocks any restricted source and study works without overlay', () async {
    final store = LocalStore.memory();
    await store.saveSetting('tracking_enabled', 'true');
    final tracker = _FakeAndroidTracker(blocking: false);
    final now = DateTime.utc(2026, 12, 18, 10);
    final c = AppController(store: store, tracker: tracker, clock: () => now);
    await c.initialize(poll: false);
    await c.saveRule(
      ActivityRule(
        id: 'yt',
        name: 'YouTube',
        sources: ['android:com.google.android.youtube'],
      ),
    );
    await c.setEarnedTime(enabled: false, focusMinutes: 5);

    // Overlay off: study switch still sees foreground app.
    tracker.front = ['android:com.google.android.youtube'];
    await c.checkTrackingHealth();
    expect(c.studySwitch?.start, isTrue);
    expect(c.studySwitch?.source, 'android:com.google.android.youtube');

    // Overlay on + split-screen with allowed app on top and blocked app in second pane.
    tracker.blocking = true;
    await c.setEarnedTime(enabled: true, focusMinutes: 5);
    tracker.front = [
      'android:com.example.notes',
      'android:com.google.android.youtube',
    ];
    await c.checkTrackingHealth();
    expect(c.blockedSource, 'android:com.google.android.youtube');
    expect(tracker.shownBlocks, contains('android:com.google.android.youtube'));

    c.dispose();
    await store.close();
  });

  test('reloadSharedState survives corrupt session rows', () async {
    final store = LocalStore.memory();
    final c = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => DateTime.utc(2026, 12, 18, 10),
    );
    await c.initialize(poll: false);
    await store.customStatement(
      "INSERT INTO sessions(id,value) VALUES('bad','{not json')",
    );
    await c.reloadSharedState();
    expect(c.history, isEmpty);
    c.dispose();
    await store.close();
  });
}
