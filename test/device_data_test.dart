import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/device_auth_storage.dart';
import 'package:grindset/data/device_data.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/platform/site_logos.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _AuthStorage extends LocalStorage {
  String? session;
  Completer<void>? gate;
  final started = Completer<void>();
  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => session != null;
  @override
  Future<String?> accessToken() async => session;
  @override
  Future<void> persistSession(String value) async {
    if (!started.isCompleted) started.complete();
    await gate?.future;
    session = value;
  }

  @override
  Future<void> removePersistedSession() async => session = null;
}

class _AndroidTracker extends NativeTracker {
  final calls = <String>[];
  @override
  bool get isAndroid => true;
  @override
  Future<AndroidTrackingStatus> initializeAndroidTracking(bool enabled) async =>
      const AndroidTrackingStatus(
        enabled: false,
        running: false,
        blockingEnabled: false,
      );
  @override
  Future<AndroidTrackingStatus> setAndroidTracking(bool enabled) async {
    calls.add('tracking $enabled');
    return const AndroidTrackingStatus(
      enabled: false,
      running: false,
      blockingEnabled: false,
    );
  }

  @override
  Future<void> forgetAndroidBlocks() async => calls.add('forget blocks');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  test(
    'reset seals auth storage against delayed and late session writes',
    () async {
      final disk = _AuthStorage()..gate = Completer<void>();
      final storage = DeviceAuthStorage(disk);
      final pending = storage.persistSession('old-session');
      await disk.started.future;
      final clear = storage.clearForReset();
      final late = storage.persistSession('late-refresh');
      disk.gate!.complete();
      await Future.wait([pending, clear, late]);
      expect(await storage.hasAccessToken(), isFalse);
      expect(await storage.accessToken(), isNull);
    },
  );

  test('device reset is local and next launch has a new identity with tracking off', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final controller = AppController(store: store, tracker: NativeTracker());
    addTearDown(controller.dispose);
    await controller.initialize(poll: false);
    final oldDevice = controller.deviceId;
    await store.saveSetting('cloud_owner', 'old-account');
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    final disk = _AuthStorage()..session = 'old-session';
    await DeviceData(
      controller: controller,
      authStorage: DeviceAuthStorage(disk),
    ).reset();
    expect(await store.setting('cloud_owner'), isNull);
    expect(await store.usage(), isEmpty);
    expect(await disk.hasAccessToken(), isFalse);
    // The old runtime is stopped, not silently reused with a different owner.
    await controller.refresh();
    final next = AppController(store: store, tracker: NativeTracker());
    addTearDown(next.dispose);
    await next.initialize(poll: false);
    expect(next.deviceId, isNot(oldDevice));
    expect(next.trackingEnabled, isFalse);
    expect(await store.setting('completion_alerts_enabled'), isNull);
    expect(next.session, isNull);
    expect(next.history, isEmpty);
    expect(next.rules, isEmpty);
  });

  // The app goes on after this instead of asking to be closed.
  test('a reset refused by a block that just began changes nothing', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final controller = AppController(store: store, tracker: NativeTracker());
    addTearDown(controller.dispose);
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(id: 'v', name: 'Video', sources: ['web:youtube.com']),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    final disk = _AuthStorage()..session = 'session';
    Future<void> reset() => DeviceData(
      controller: controller,
      authStorage: DeviceAuthStorage(disk),
    ).reset();
    await controller.setUnlockPause(30);
    await expectLater(reset(), throwsA(isA<UnlockPauseNeeded>()));
    await controller.setStrictMode(true);
    await expectLater(reset(), throwsA(isA<StrictModeLocked>()));
    expect(await disk.hasAccessToken(), isTrue);
    expect(await store.rules(), hasLength(1));
    expect(controller.focusing, isTrue);
    // Nor is the app left as if it were being reset.
    await controller.saveRule(
      ActivityRule(id: 'g', name: 'Games', sources: ['web:game.test']),
    );
    await controller.setFocusHours([
      ScheduleWindow(weekdays: [1], startMinute: 0, endMinute: 60),
    ]);
    expect(controller.focusHours, hasLength(1));
  });

  // Source: "Reset this device" says it erases everything, but Android kept
  // which apps it had blocked in the last days, and when.
  test('device reset on Android forgets what was blocked, once stopped', () async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final tracker = _AndroidTracker();
    final controller = AppController(store: store, tracker: tracker);
    addTearDown(controller.dispose);
    await controller.initialize(poll: false);
    await DeviceData(controller: controller).reset();
    expect(tracker.calls, ['tracking false', 'forget blocks']);
  });

  test(
    'device reset removes cached site logos and completes after account deletion under strict mode',
    () async {
      final logosDir = await Directory.systemTemp.createTemp(
        'grindset-logos-reset-',
      );
      addTearDown(() async {
        if (await logosDir.exists()) await logosDir.delete(recursive: true);
      });
      await File(
        '${logosDir.path}${Platform.pathSeparator}example.com',
      ).writeAsBytes([1, 2, 3]);
      final store = LocalStore.memory();
      addTearDown(store.close);
      final controller = AppController(store: store, tracker: NativeTracker());
      addTearDown(controller.dispose);
      await controller.initialize(poll: false);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);
      await expectLater(
        controller.prepareForReset(),
        throwsA(isA<StrictModeLocked>()),
      );
      controller.accountDeleted = true;
      controller.siteLogos = SiteLogos(logosDir);
      await DeviceData(controller: controller).reset();
      expect(await logosDir.exists(), isFalse);
    },
  );
}
