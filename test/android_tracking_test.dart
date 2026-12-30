import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Android extends NativeTracker {
  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  late LocalStore store;
  late AppController controller;
  late DateTime now;
  late bool enabled;
  late bool running;
  late bool failRead;
  late int failShows;
  late bool usageAccess;
  late String? nativeError;
  late String? foreground;
  late List<Map<String, Object>> records;
  late List<MethodCall> calls;

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    enabled = true;
    running = true;
    failRead = false;
    failShows = 0;
    usageAccess = true;
    nativeError = null;
    foreground = null;
    records = [];
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'initializeTracking':
            case 'trackingStatus':
              return {
                'enabled': enabled,
                'running': running,
                'blockingEnabled': true,
                'error': nativeError,
              };
            case 'setTrackingEnabled':
              enabled = (call.arguments as Map)['enabled'] == true;
              return {
                'enabled': enabled,
                'running': enabled && running,
                'blockingEnabled': true,
                'error': nativeError,
              };
            case 'hasUsageAccess':
              return usageAccess;
            case 'appDetails':
              return <String, Object>{};
            case 'foregroundSource':
              return foreground;
            case 'foregroundSources':
              return foreground == null ? <String>[] : <String>[foreground!];
            case 'readUsage':
              if (failRead) {
                throw PlatformException(
                  code: 'USER_LOCKED',
                  message: 'Unlock the device.',
                );
              }
              return records;
            case 'showBlock':
              if (failShows > 0) {
                failShows--;
                throw PlatformException(code: 'OVERLAY', message: 'No window.');
              }
              return null;
            case 'hideBlock':
            case 'setEarnedTitle':
            case 'setStudyAction':
            case 'requestUsageAccess':
              return null;
            default:
              throw StateError('Unexpected Android request: ${call.method}');
          }
        });
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: _Android(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
  });

  tearDown(() async {
    controller.dispose();
    await store.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, null);
  });

  test(
    'permission interruption remains visible after refresh and reopen',
    () async {
      nativeError = 'Usage Access is required for background tracking.';
      usageAccess = false;
      running = false;
      calls.clear();
      await controller.refresh();
      expect(controller.trackingError, nativeError);
      expect(calls.where((call) => call.method == 'readUsage'), isEmpty);
      controller.dispose();
      controller = AppController(
        store: store,
        tracker: _Android(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      expect(controller.trackingError, nativeError);
      await controller.refresh();
      expect(controller.trackingError, nativeError);
      nativeError = null;
      usageAccess = true;
      running = true;
      await controller.refresh();
      expect(controller.trackingError, isNull);
    },
  );

  test(
    'tracking review does not reopen already granted Usage Access',
    () async {
      calls.clear();
      await controller.enableTracking();
      expect(
        calls.where((call) => call.method == 'requestUsageAccess'),
        isEmpty,
      );
    },
  );

  test('tracking review requests missing Usage Access', () async {
    usageAccess = false;
    running = false;
    calls.clear();
    await controller.enableTracking();
    expect(
      calls.where((call) => call.method == 'requestUsageAccess'),
      hasLength(1),
    );
  });

  test(
    'native background intervals retain identity across overlapping imports',
    () async {
      final start = now.subtract(const Duration(minutes: 2));
      records = [
        {
          'source': 'android:example.app',
          'start': start.millisecondsSinceEpoch,
          'end': now.millisecondsSinceEpoch,
        },
      ];
      await controller.refresh();
      expect(
        controller.deviceUsage(controller.deviceId),
        const Duration(minutes: 2),
      );
      final originalId = controller.usage.single.id;
      now = now.add(const Duration(minutes: 1));
      records.single['end'] = now.millisecondsSinceEpoch;
      for (var tick = 0; tick < 15; tick++) {
        await controller.refresh();
      }
      expect(controller.usage.single.id, originalId);
      expect(
        controller.deviceUsage(controller.deviceId),
        const Duration(minutes: 3),
      );
      expect(
        await store.setting('android_imported_until'),
        now.toIso8601String(),
      );
    },
  );

  test(
    'failed native reads do not advance the durable import checkpoint',
    () async {
      failRead = true;
      await controller.refresh();
      expect(controller.trackingError, contains('Unlock the device'));
      expect(await store.setting('android_imported_until'), isNull);
      expect(controller.usage, isEmpty);
    },
  );

  test('Android daily rules use the shared accounting policy and cannot be waved away', () async {
    records = [
      {
        'source': 'android:example.app',
        'start': now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
        'end': now.millisecondsSinceEpoch,
      },
    ];
    foreground = 'android:example.app';
    await controller.saveRule(
      ActivityRule(
        id: 'activity',
        name: 'Distractions',
        dailyMinutes: 1,
        sources: ['android:example.app', 'android:another.app'],
      ),
    );
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(controller.blockedSource, 'android:example.app');
    expect(calls.where((c) => c.method == 'showBlock'), hasLength(1));
    // Leaving the block screen does not lift it: the app is blocked again.
    controller.dismissBlock();
    now = now.add(const Duration(seconds: 1));
    await controller.refresh();
    expect(controller.blockedSource, 'android:example.app');
    foreground = 'android:another.app';
    await controller.refresh();
    expect(controller.blockedSource, 'android:another.app');
  });

  test(
    'a strict lock on Android leaves uninstall screens open',
    () async {
      records = [
        {
          'source': 'android:example.app',
          'start': now
              .subtract(const Duration(minutes: 2))
              .millisecondsSinceEpoch,
          'end': now.millisecondsSinceEpoch,
        },
      ];
      await controller.saveRule(
        ActivityRule(
          id: 'activity',
          name: 'Distractions',
          dailyMinutes: 1,
          sources: ['android:example.app'],
        ),
      );
      await controller.refresh();
      await controller.setStrictMode(true);
      expect(controller.strictLock, 'while a daily limit is reached');
      foreground = 'android:com.google.android.packageinstaller';
      await controller.refresh();
      expect(controller.blockedSource, isNull);
    },
  );

  test(
    'a notification stop remains authoritative if its Dart callback was lost',
    () async {
      foreground = 'android:example.app';
      await controller.saveRule(
        ActivityRule(
          id: 'activity',
          name: 'Distractions',
          dailyMinutes: 1,
          sources: [foreground!],
        ),
      );
      records = [
        {
          'source': foreground!,
          'start': now
              .subtract(const Duration(minutes: 1))
              .millisecondsSinceEpoch,
          'end': now.millisecondsSinceEpoch,
        },
      ];
      await controller.refresh();
      expect(controller.blockedSource, isNotNull);
      calls.clear();
      enabled = false;
      await controller.refresh();
      expect(controller.trackingEnabled, isFalse);
      expect(controller.blockedSource, isNull);
      expect(await store.setting('tracking_enabled'), 'false');
      expect(calls.where((c) => c.method == 'readUsage'), isEmpty);
      expect(calls.where((c) => c.method == 'setTrackingEnabled'), isEmpty);
    },
  );

  // Source: "there should be like something showing how much earned minutes
  // already"; the captain chose the tracking notification's title among its
  // places.
  test('the tracking notification is told the balance as it changes', () async {
    List<Object?> titles() => [
      for (final c in calls)
        if (c.method == 'setEarnedTitle') (c.arguments as Map)['title'],
    ];
    await controller.refresh();
    expect(titles(), isEmpty);
    await controller.saveRule(
      ActivityRule(
        id: 'activity',
        name: 'Distractions',
        dailyMinutes: 60,
        sources: ['android:example.app'],
      ),
    );
    await controller.refresh();
    await controller.refresh();
    expect(titles(), ['No earned time left']);
    controller.history = [
      FocusSession(
        id: 'morning',
        phase: SessionPhase.focus,
        start: now.subtract(const Duration(hours: 2)),
        end: now.subtract(const Duration(hours: 1)),
      ),
    ];
    await controller.refresh();
    expect(titles(), ['No earned time left', '12 min of earned time left']);
    await controller.deleteRule('activity');
    await controller.refresh();
    expect(titles().last, isNull);
    expect(titles(), hasLength(3));
  });
  Future<void> alwaysRestrict(String source) => controller.saveRule(
    ActivityRule(
      id: 'schedule',
      name: 'Always',
      sources: [source],
      schedules: [
        ScheduleWindow(
          weekdays: [1, 2, 3, 4, 5, 6, 7],
          startMinute: 0,
          endMinute: 1439,
        ),
      ],
    ),
  );

  Iterable<MethodCall> shows() => calls.where((c) => c.method == 'showBlock');

  // Source: "a one-tap on/off study switch"; on Android the tracking
  // notification's button, which goes to Dart, while Dart owns its state.
  test('the notification\'s study button follows the app in front, and its '
      'taps start and end study', () async {
    const app = 'android:example.app';
    Iterable<Map> studyActions() => [
      for (final c in calls)
        if (c.method == 'setStudyAction') c.arguments as Map,
    ];
    Future<void> tap(bool start, [String? source]) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            NativeTracker.channel.name,
            NativeTracker.channel.codec.encodeMethodCall(
              MethodCall('studyRequested', {'start': start, 'source': source}),
            ),
            (_) {},
          );
    }

    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: [app],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    controller.earnedTimeEnabled = false;
    await controller.refresh();
    expect(studyActions().last, {
      'label': null,
      'source': null,
      'start': false,
    });
    foreground = app;
    await controller.refresh();
    expect(studyActions().last, {
      'label': 'Studying: ${sourceName(app)}',
      'source': app,
      'start': true,
    });
    final sent = studyActions().length;
    await controller.refresh();
    expect(studyActions(), hasLength(sent));
    // A stale "Done studying" tap ends nothing that is not running.
    await tap(false);
    expect(controller.studying, isNull);
    await tap(true, app);
    expect(controller.studying?.source, app);
    // Told at once, not on the next check.
    await pumpEventQueue();
    expect(studyActions().last, {
      'label': 'Done studying',
      'source': app,
      'start': false,
    });
    final id = controller.studying!.id;
    await tap(true, app);
    expect(controller.studying!.id, id);
    // The home screen, the shade and Grindset come back as no app.
    foreground = null;
    now = now.add(const Duration(seconds: 3));
    await controller.refresh();
    expect(controller.studying, isNotNull);
    foreground = app;
    now = now.add(const Duration(seconds: 3));
    await controller.refresh();
    // Another app pauses it; Done studying still ends it.
    foreground = 'android:other.app';
    now = now.add(const Duration(seconds: 3));
    await controller.refresh();
    expect(controller.studying?.id, id);
    expect(studyActions().last, {
      'label': 'Done studying',
      'source': app,
      'start': false,
    });
    await tap(false);
    expect(controller.studying, isNull);
    await pumpEventQueue();
    expect(studyActions().last['label'], isNull);
    expect((await store.studyPeriods()).single.source, app);
    // Never offered for a blocked app.
    foreground = app;
    await alwaysRestrict(app);
    await controller.refresh();
    expect(studyActions().last['label'], isNull);
    await tap(true, app);
    expect(controller.studying, isNull);
  });

  test('a blocked app that stays in front is asked to be covered on every check', () async {
    foreground = 'android:example.app';
    await alwaysRestrict(foreground!);
    calls.clear();
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(controller.blockedSource, 'android:example.app');
    expect(shows(), hasLength(1));
    now = now.add(const Duration(seconds: 1));
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(controller.blockedSource, 'android:example.app');
    expect(shows(), hasLength(2));
  });

  test('a block screen that failed to show is shown on the next check', () async {
    foreground = 'android:example.app';
    await alwaysRestrict(foreground!);
    calls.clear();
    failShows = 1;
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(controller.blockedSource, 'android:example.app');
    expect(shows(), hasLength(1));
    expect(failShows, 0);
    now = now.add(const Duration(seconds: 1));
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(shows(), hasLength(2));
    expect(controller.blockedSource, 'android:example.app');
  });

  test('a failing usage import does not stop a restricted app being blocked', () async {
    foreground = 'android:example.app';
    await alwaysRestrict(foreground!);
    calls.clear();
    failRead = true;
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(calls.where((c) => c.method == 'readUsage'), isNotEmpty);
    expect(controller.trackingError, contains('Unlock the device'));
    expect(controller.blockedSource, 'android:example.app');
    expect(controller.blockMessage, 'Scheduled restriction');
    expect(shows(), hasLength(1));
  });

  test(
    'skips redundant hasUsageAccess IPC when trackingStatus includes it',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'trackingStatus':
                return {
                  'enabled': true,
                  'running': true,
                  'hasUsageAccess': true,
                  'blockingEnabled': true,
                  'error': null,
                };
              case 'foregroundSources':
                return <String>[];
              case 'readUsage':
                return <Map<String, Object>>[];
              case 'setEarnedTitle':
              case 'setStudyAction':
                return null;
              default:
                throw StateError('Unexpected Android request: ${call.method}');
            }
          });
      calls.clear();
      await controller.refresh();
      expect(controller.accessGranted, isTrue);
      expect(calls.where((c) => c.method == 'hasUsageAccess'), isEmpty);
    },
  );
}
