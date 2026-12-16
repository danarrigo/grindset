import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// Source: "sometimes uses YouTube for study ... doesn't want that time to eat
// their daily fun budget": a one-tap study switch for the app in front.

class _Windows extends NativeTracker {
  String? source = 'windows:player.exe';
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  ForegroundApp? foreground() {
    final current = source;
    return current == null
        ? null
        : ForegroundApp(current, 'Test app', processId: 42);
  }
}

class _Android extends NativeTracker {
  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
}

class _Alerts extends CompletionAlerts {
  _Alerts() : super(android: false);
  final shown = <(String, String)>[];
  @override
  Future<void> showStudy(String title, String body) async =>
      shown.add((title, body));
}

const _player = 'windows:player.exe';
const _video = 'android:com.google.android.youtube';

UsageInterval _use(
  String id,
  String device,
  String source,
  DateTime start,
  Duration length,
) => UsageInterval(
  id: id,
  deviceId: device,
  source: source,
  start: start,
  end: start.add(length),
);

StudyPeriod _study(
  String device,
  String source,
  DateTime start,
  Duration length,
) => StudyPeriod(
  id: '$device-$source-$start',
  deviceId: device,
  source: source,
  start: start,
  end: start.add(length),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  group('accounting', () {
    final ten = DateTime.utc(2026, 12, 16, 10);
    final rule = ActivityRule(
      id: 'video',
      name: 'Video',
      sources: [_video],
      focusBlock: false,
      dailyMinutes: 30,
    );
    String? reason(Iterable<StudyPeriod> study) => blockingReason(
      rule: rule,
      now: ten.add(const Duration(minutes: 40)),
      location: tz.UTC,
      intervals: [_use('u', 'phone', _video, ten, const Duration(minutes: 40))],
      study: study,
    );

    test('study time on that device and app is left out of the daily '
        'limit, and nowhere else', () {
      expect(reason(const []), 'Daily budget reached');
      expect(
        reason([_study('phone', _video, ten, const Duration(minutes: 20))]),
        isNull,
      );
      // Another device's study, or study in another app, does not count here.
      expect(
        reason([_study('pc', _video, ten, const Duration(minutes: 20))]),
        'Daily budget reached',
      );
      expect(
        reason([
          _study(
            'phone',
            'android:other.app',
            ten,
            const Duration(minutes: 20),
          ),
        ]),
        'Daily budget reached',
      );
      // Only the part inside the period is left out.
      expect(
        reason([_study('phone', _video, ten, const Duration(minutes: 5))]),
        'Daily budget reached',
      );
    });

    late LocalStore store;
    late AppController controller;
    late DateTime now;
    setUp(() async {
      now = ten.add(const Duration(minutes: 30));
      store = LocalStore.memory();
      controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(rule);
      await store.putUsage(
        _use(
          'u',
          controller.deviceId,
          _video,
          ten,
          const Duration(minutes: 30),
        ),
      );
      await store.putUsage(
        _use('pc', 'pc', 'android:other.app', ten, const Duration(minutes: 1)),
      );
      await controller.reloadUsage();
      // 100 focused minutes earn 20.
      controller.history = [
        FocusSession(
          id: 'focus',
          phase: SessionPhase.focus,
          start: ten.subtract(const Duration(hours: 4)),
          end: ten.subtract(const Duration(hours: 2, minutes: 20)),
        ),
      ];
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
    });

    test(
      'earned minutes skip study time on that device and app only',
      () async {
        expect(controller.earnedLeft, 0);
        await store.putStudyPeriods([
          _study('pc', _video, ten, const Duration(minutes: 20)),
          _study(
            controller.deviceId,
            'android:other.app',
            ten,
            const Duration(minutes: 20),
          ),
        ]);
        await controller.reloadUsage();
        expect(controller.earnedLeft, 0);
        await store.putStudyPeriods([
          _study(controller.deviceId, _video, ten, const Duration(minutes: 20)),
        ]);
        await controller.reloadUsage();
        expect(controller.earnedLeft, 10);
      },
    );

    test('a running study period counts until now', () async {
      await store.putStudyPeriods([
        _study(controller.deviceId, _video, ten, const Duration(minutes: 20)),
      ]);
      await controller.reloadUsage();
      controller.studying = (
        id: 'running',
        source: _video,
        start: ten.add(const Duration(minutes: 20)),
        seen: ten.add(const Duration(minutes: 20)),
      );
      expect(controller.earnedLeft, 20);
      now = now.add(const Duration(minutes: 10));
      await store.putUsage(
        _use(
          'u',
          controller.deviceId,
          _video,
          ten,
          const Duration(minutes: 40),
        ),
      );
      await controller.reloadUsage();
      expect(controller.earnedLeft, 20);
      controller.earnedTimeEnabled = false;
      expect(controller.restrictionForSource(_video), isNull);
    });

    test('AI pass time still counts toward daily limits', () async {
      controller.earnedTimeEnabled = false;
      now = ten.add(const Duration(minutes: 40));
      await store.putUsage(
        _use(
          'u',
          controller.deviceId,
          _video,
          ten,
          const Duration(minutes: 40),
        ),
      );
      await store.putAiPasses([
        AiPass(
          id: 'pass',
          deviceId: controller.deviceId,
          source: _video,
          start: ten,
          end: ten.add(const Duration(minutes: 20)),
        ),
      ]);
      await controller.reloadUsage();
      expect(controller.restrictionForSource(_video), 'Daily budget reached');
      await store.putStudyPeriods([
        _study(controller.deviceId, _video, ten, const Duration(minutes: 20)),
      ]);
      await controller.reloadUsage();
      expect(controller.restrictionForSource(_video), isNull);
    });
  });

  group('the switch on Windows', () {
    late LocalStore store;
    late AppController controller;
    late _Windows tracker;
    late DateTime now;

    setUp(() async {
      now = DateTime.utc(2026, 12, 16, 10);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method == 'appDetails') return <String, Object>{};
            if (call.method == 'setStudyHotkey') return true;
            expect(call.method, 'activityState');
            return {
              'current': true,
              'idleMs': 0,
              'idleKnown': true,
              'mediaAvailable': true,
              'mediaPlaying': false,
            };
          });
      store = LocalStore.memory();
      await store.saveSetting('tracking_enabled', 'true');
      tracker = _Windows();
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: [_player],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      controller.earnedTimeEnabled = false;
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, null);
    });

    Future<void> at(Duration after, {String? source}) async {
      now = DateTime.utc(2026, 12, 16, 10).add(after);
      if (source != null) tracker.source = source;
      await controller.refresh();
    }

    test(
      'turning it on and off records one period for the app in front',
      () async {
        expect(controller.studySwitch, isNull);
        await at(Duration.zero);
        expect(controller.studySwitch, (
          start: true,
          source: _player,
          label: 'Studying: ${sourceName(_player)}',
        ));
        await controller.startStudy(_player);
        expect(controller.studySwitch?.label, 'Done studying');
        expect(controller.studySwitch?.start, isFalse);
        // Saved on this device, so a restart can end it.
        expect(await store.setting('active_study'), contains(_player));
        await at(const Duration(seconds: 30));
        await controller.endStudy();
        expect(controller.studying, isNull);
        final period = (await store.studyPeriods()).single;
        expect(period.source, _player);
        expect(period.deviceId, controller.deviceId);
        expect(period.start, DateTime.utc(2026, 12, 16, 10));
        expect(period.end, DateTime.utc(2026, 12, 16, 10, 0, 30));
        expect(await store.setting('active_study'), '');
        expect(controller.studySwitch?.start, isTrue);
      },
    );

    test('the shell, Grindset and a lock screen do not end it; another app '
        'does, when the app was last seen', () async {
      await at(Duration.zero);
      await controller.startStudy(_player);
      await at(const Duration(seconds: 5), source: 'windows:explorer.exe');
      await at(const Duration(seconds: 6), source: 'windows:grindset.exe');
      await at(const Duration(seconds: 7), source: 'windows:searchhost.exe');
      tracker.source = null;
      await at(const Duration(seconds: 8));
      expect(controller.studying, isNotNull);
      await at(const Duration(seconds: 20), source: _player);
      await at(const Duration(seconds: 21), source: 'windows:editor.exe');
      expect(controller.studying, isNull);
      final period = (await store.studyPeriods()).single;
      expect(period.end, DateTime.utc(2026, 12, 16, 10, 0, 20));
    });

    test('the app away for over 2 minutes, whatever is in front, ends it '
        'when the app was last seen, and later use counts', () async {
      controller.earnedTimeEnabled = true;
      controller.history = [
        FocusSession(
          id: 'focus',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 12, 16, 8),
          end: DateTime.utc(2026, 12, 16, 8, 50),
        ),
      ];
      await at(Duration.zero);
      await controller.startStudy(_player);
      await at(const Duration(seconds: 5));
      tracker.source = null;
      await at(const Duration(seconds: 30));
      await at(const Duration(seconds: 60), source: 'windows:grindset.exe');
      await at(const Duration(seconds: 90), source: 'windows:explorer.exe');
      tracker.source = null;
      await at(const Duration(minutes: 2, seconds: 5));
      expect(controller.studying, isNotNull);
      await at(const Duration(minutes: 2, seconds: 6));
      expect(controller.studying, isNull);
      expect(await store.setting('active_study'), '');
      final period = (await store.studyPeriods()).single;
      expect(period.end, DateTime.utc(2026, 12, 16, 10, 0, 5));
      for (var s = 0; s <= 60; s += 5) {
        await at(Duration(hours: 10, seconds: s), source: _player);
      }
      expect(controller.studying, isNull);
      expect(controller.studySwitch?.start, isTrue);
      await controller.reloadUsage();
      expect(controller.earnedLeft, 9);
    });

    test('the app away for under 2 minutes keeps it running', () async {
      await at(Duration.zero);
      await controller.startStudy(_player);
      final id = controller.studying!.id;
      await at(const Duration(seconds: 5));
      tracker.source = null;
      await at(const Duration(seconds: 60));
      await at(
        const Duration(minutes: 1, seconds: 30),
        source: 'windows:grindset.exe',
      );
      await at(const Duration(minutes: 2, seconds: 5), source: _player);
      expect(controller.studying?.id, id);
      tracker.source = null;
      await at(const Duration(minutes: 4, seconds: 5));
      expect(controller.studying?.id, id);
      expect(await store.studyPeriods(), isEmpty);
    });

    test('the tray offers the last real app while the shell is in front, and '
        'opening the tray ends nothing', () async {
      await at(Duration.zero);
      await at(const Duration(seconds: 1), source: 'windows:explorer.exe');
      expect(controller.studySwitch?.source, _player);
      expect(controller.studySwitch?.start, isTrue);
      await controller.startStudy(_player);
      await at(const Duration(seconds: 2), source: 'windows:explorer.exe');
      expect(controller.studying?.source, _player);
      expect(controller.studySwitch?.label, 'Done studying');
    });

    test(
      'time in the app while studying counts against neither earned '
      'minutes nor its daily limit, from the moment it is turned on',
      () async {
        controller.earnedTimeEnabled = true;
        controller.history = [
          FocusSession(
            id: 'focus',
            phase: SessionPhase.focus,
            start: DateTime.utc(2026, 12, 16, 8),
            end: DateTime.utc(2026, 12, 16, 8, 50),
          ),
        ];
        for (var s = 0; s <= 60; s += 5) {
          await at(Duration(seconds: s));
        }
        await controller.reloadUsage();
        expect(controller.earnedLeft, 9);
        await controller.startStudy(_player);
        for (var s = 65; s <= 300; s += 5) {
          await at(Duration(seconds: s));
        }
        await controller.reloadUsage();
        expect(
          controller.ruleUsage(controller.rules.single),
          const Duration(minutes: 5),
        );
        expect(controller.earnedLeft, 9);
        expect(controller.earnedBalance?.left, 9);
        expect(controller.restrictionForSource(_player), isNull);
        await controller.endStudy();
        for (var s = 305; s <= 420; s += 5) {
          await at(Duration(seconds: s));
        }
        await controller.reloadUsage();
        expect(controller.earnedLeft, 7);
      },
    );

    test('a period ends with its account day', () async {
      await at(const Duration(hours: 13, minutes: 59));
      await controller.startStudy(_player);
      await at(const Duration(hours: 13, minutes: 59, seconds: 59));
      await at(const Duration(hours: 14, seconds: 1));
      expect(controller.studying, isNull);
      final period = (await store.studyPeriods()).single;
      expect(period.end, DateTime.utc(2026, 12, 16, 23, 59, 59));
      expect(controller.studySwitch?.start, isTrue);
    });

    test('a period running when Grindset stopped ends when its app was last '
        'seen, never later', () async {
      await at(Duration.zero);
      await controller.startStudy(_player);
      await at(const Duration(seconds: 5));
      await at(const Duration(seconds: 12));
      await at(const Duration(seconds: 15));
      controller.dispose();
      now = now.add(const Duration(minutes: 10));
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      expect(controller.studying, isNull);
      expect(await store.setting('active_study'), '');
      final period = (await store.studyPeriods(pendingOnly: true)).single;
      expect(period.start, DateTime.utc(2026, 12, 16, 10));
      expect(period.end, DateTime.utc(2026, 12, 16, 10, 0, 12));
    });

    test('a broken saved period is dropped on restart', () async {
      await store.saveSetting('active_study', '{"id":1}');
      controller.dispose();
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      expect(controller.studying, isNull);
      expect(await store.studyPeriods(), isEmpty);
    });

    test('it is never offered for a blocked app and opens nothing', () async {
      await controller.saveRule(
        ActivityRule(
          id: 'always',
          name: 'Always',
          sources: [_player],
          schedules: [
            ScheduleWindow(
              weekdays: [1, 2, 3, 4, 5, 6, 7],
              startMinute: 0,
              endMinute: 1439,
            ),
          ],
        ),
      );
      await at(Duration.zero);
      expect(controller.restrictionForSource(_player), 'Scheduled restriction');
      expect(controller.studySwitch, isNull);
      await controller.startStudy(_player);
      expect(controller.studying, isNull);
      expect(controller.restrictionForSource(_player), 'Scheduled restriction');
    });

    test('no earned minutes left keeps it blocked and not offered', () async {
      controller.earnedTimeEnabled = true;
      await at(Duration.zero);
      expect(
        controller.restrictionForSource(_player),
        AppController.noEarnedTime,
      );
      expect(controller.studySwitch, isNull);
    });

    test('apps outside blocking rules are not offered', () async {
      await at(Duration.zero, source: 'windows:editor.exe');
      expect(controller.studySwitch, isNull);
    });

    test('strict mode allows turning it on', () async {
      controller.strictMode = true;
      await at(Duration.zero);
      await controller.startStudy(_player);
      expect(controller.studying?.source, _player);
    });

    test('a site in a browser is the app for the switch', () async {
      await controller.saveRule(
        ActivityRule(
          id: 'site',
          name: 'Site',
          sources: ['web:youtube.com'],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method == 'appDetails') return <String, Object>{};
            return {
              'current': true,
              'idleMs': 0,
              'idleKnown': true,
              'mediaAvailable': true,
              'mediaPlaying': false,
              'host': 'youtube.com',
            };
          });
      await at(Duration.zero, source: 'windows:chrome.exe');
      expect(controller.studySwitch?.source, 'web:youtube.com');
      await controller.startStudy('web:youtube.com');
      await at(const Duration(seconds: 5));
      expect(controller.studying?.source, 'web:youtube.com');
      await at(const Duration(seconds: 6), source: _player);
      expect(controller.studying, isNull);
      expect(
        (await store.studyPeriods()).single.end,
        DateTime.utc(2026, 12, 16, 10, 0, 5),
      );
    });
  });

  group('the switch on Android', () {
    late LocalStore store;
    late AppController controller;
    late DateTime now;
    late String? foreground;
    late List<MethodCall> calls;

    setUp(() async {
      now = DateTime.utc(2026, 12, 16, 10);
      foreground = null;
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'initializeTracking':
              case 'trackingStatus':
              case 'setTrackingEnabled':
                return {
                  'enabled': true,
                  'running': true,
                  'blockingEnabled': true,
                  'error': null,
                };
              case 'hasUsageAccess':
                return true;
              case 'appDetails':
                return <String, Object>{};
              case 'foregroundSource':
                return foreground;
              case 'readUsage':
                return <Object>[];
              default:
                return null;
            }
          });
      store = LocalStore.memory();
      controller = AppController(
        store: store,
        tracker: _Android(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: [_video],
          focusBlock: false,
          dailyMinutes: 30,
        ),
      );
      controller.earnedTimeEnabled = false;
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, null);
    });

    Future<void> at(Duration after, String? source) async {
      now = DateTime.utc(2026, 12, 16, 10).add(after);
      foreground = source;
      await controller.refresh();
    }

    Map studyAction() =>
        calls.lastWhere((c) => c.method == 'setStudyAction').arguments as Map;

    test('the home screen or a locked screen for over 2 minutes ends it when '
        'the app was last seen, and later use counts', () async {
      await at(Duration.zero, _video);
      await controller.startStudy(_video);
      await at(const Duration(seconds: 10), _video);
      await at(const Duration(seconds: 30), null);
      await at(const Duration(minutes: 2, seconds: 10), null);
      expect(controller.studying, isNotNull);
      await at(const Duration(minutes: 2, seconds: 11), null);
      expect(controller.studying, isNull);
      expect(studyAction()['label'], isNull);
      expect(await store.setting('active_study'), '');
      final period = (await store.studyPeriods()).single;
      expect(period.start, DateTime.utc(2026, 12, 16, 10));
      expect(period.end, DateTime.utc(2026, 12, 16, 10, 0, 10));
      await at(const Duration(hours: 10), _video);
      expect(controller.studying, isNull);
      expect(studyAction()['label'], 'Studying: ${sourceName(_video)}');
      await store.putUsage(
        _use(
          'later',
          controller.deviceId,
          _video,
          DateTime.utc(2026, 12, 16, 20),
          const Duration(minutes: 40),
        ),
      );
      now = DateTime.utc(2026, 12, 16, 20, 40);
      await controller.reloadUsage();
      expect(controller.restrictionForSource(_video), 'Daily budget reached');
    });

    test('the home screen for under 2 minutes keeps it running', () async {
      await at(Duration.zero, _video);
      await controller.startStudy(_video);
      final id = controller.studying!.id;
      await at(const Duration(seconds: 10), _video);
      await at(const Duration(minutes: 1), null);
      await at(const Duration(minutes: 2, seconds: 10), _video);
      expect(controller.studying?.id, id);
      await at(const Duration(minutes: 4), null);
      expect(controller.studying?.id, id);
      expect(studyAction()['label'], 'Done studying');
      expect(await store.studyPeriods(), isEmpty);
    });
  });

  test(
    'stored study periods keep pending ones and drop old synced ones',
    () async {
      final store = LocalStore.memory();
      addTearDown(store.close);
      final day = DateTime.utc(2026, 12, 16, 10);
      await store.putStudyPeriods([
        _study(
          'a',
          _video,
          day.subtract(const Duration(days: 9)),
          const Duration(minutes: 5),
        ),
      ]);
      await store.putStudyPeriods([
        _study(
          'b',
          _video,
          day.subtract(const Duration(days: 10)),
          const Duration(minutes: 5),
        ),
        _study('c', _video, day, const Duration(minutes: 5)),
      ], pending: false);
      expect(
        (await store.studyPeriods()).map((p) => p.deviceId),
        unorderedEquals(['a', 'c']),
      );
      expect(
        (await store.studyPeriods(pendingOnly: true)).map((p) => p.deviceId),
        ['a'],
      );
      expect(
        jsonDecode(await store.setting('study_periods') ?? '[]'),
        hasLength(2),
      );
    },
  );

  // Source: "a global keyboard shortcut on Windows, Ctrl+Alt+Shift+S", with a
  // toast on every press and a one-time tip.
  group('the shortcut on Windows', () {
    late LocalStore store;
    late AppController controller;
    late _Windows tracker;
    late _Alerts alerts;
    late DateTime now;
    late bool free;
    late List<bool> hotkeyCalls;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<AppController> open() async {
      final opened = AppController(
        store: store,
        tracker: tracker,
        completionAlerts: alerts,
        clock: () => now,
      );
      await opened.initialize(poll: false);
      return opened;
    }

    setUp(() async {
      now = DateTime.utc(2026, 12, 16, 10);
      free = true;
      hotkeyCalls = [];
      messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
        call,
      ) async {
        if (call.method == 'appDetails') return <String, Object>{};
        if (call.method == 'setStudyHotkey') {
          final enabled = (call.arguments as Map)['enabled'] as bool;
          hotkeyCalls.add(enabled);
          return enabled && free;
        }
        return {
          'current': true,
          'idleMs': 0,
          'idleKnown': true,
          'mediaAvailable': true,
          'mediaPlaying': false,
        };
      });
      store = LocalStore.memory();
      await store.saveSetting('tracking_enabled', 'true');
      tracker = _Windows();
      alerts = _Alerts();
      controller = await open();
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: [_player],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      controller.earnedTimeEnabled = false;
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
      messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, null);
    });

    Future<void> at(Duration after, {String? source}) async {
      now = DateTime.utc(2026, 12, 16, 10).add(after);
      if (source != null) tracker.source = source;
      await controller.refresh();
    }

    Future<void> press(int toasts) async {
      await messenger.handlePlatformMessage(
        NativeTracker.windowsChannel.name,
        NativeTracker.windowsChannel.codec.encodeMethodCall(
          const MethodCall('studyHotkey'),
        ),
        (_) {},
      );
      for (var i = 0; i < 200 && alerts.shown.length < toasts; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(alerts.shown, hasLength(toasts));
    }

    test('it is held only while tracking is on', () async {
      expect(hotkeyCalls, [true]);
      expect(controller.studyHotkeyRegistered, isTrue);
      await controller.disableTracking();
      expect(hotkeyCalls, [true, false]);
      expect(controller.studyHotkeyRegistered, isFalse);
      await controller.enableTracking();
      expect(hotkeyCalls, [true, false, true]);
      expect(controller.studyHotkeyRegistered, isTrue);
    });

    test('pressing it starts studying in the app in front, then ends it, '
        'and says so each time', () async {
      await at(Duration.zero, source: 'windows:editor.exe');
      await at(const Duration(seconds: 1), source: _player);
      alerts.shown.clear();
      await press(1);
      expect(controller.studying?.source, _player);
      expect(alerts.shown.last, (
        'Studying: player',
        "This time doesn't count. Press Ctrl+Alt+Shift+S again when you're done.",
      ));
      await at(const Duration(seconds: 30));
      await press(2);
      expect(controller.studying, isNull);
      expect(alerts.shown.last, ('Done studying', 'player counts again.'));
      expect((await store.studyPeriods()).single.source, _player);
    });

    test('pressing it with no rule app in front changes nothing', () async {
      await at(Duration.zero, source: 'windows:editor.exe');
      alerts.shown.clear();
      await press(1);
      expect(controller.studying, isNull);
      expect(alerts.shown.single, (
        'Study switch',
        'Open an app or site from your blocking rules to study in it.',
      ));
    });

    test('pressing it in a blocked app says it is blocked', () async {
      controller.earnedTimeEnabled = true;
      await at(Duration.zero);
      expect(controller.restrictionForSource(_player), isNotNull);
      alerts.shown.clear();
      await press(1);
      expect(controller.studying, isNull);
      expect(alerts.shown.single, (
        'Study switch',
        "player is blocked now. The study switch can't open it.",
      ));
    });

    test('the tip is shown once on this device, and never again', () async {
      await at(Duration.zero, source: 'windows:editor.exe');
      expect(alerts.shown, isEmpty);
      await at(const Duration(seconds: 1), source: _player);
      expect(alerts.shown, [
        ('Studying in player?', "Press Ctrl+Alt+Shift+S so it doesn't count."),
      ]);
      await at(const Duration(seconds: 2), source: 'windows:editor.exe');
      await at(const Duration(seconds: 3), source: _player);
      expect(alerts.shown, hasLength(1));
      expect(await store.setting('study_tip_shown'), 'true');
      controller.dispose();
      alerts = _Alerts();
      controller = await open();
      controller.earnedTimeEnabled = false;
      await at(const Duration(seconds: 4), source: _player);
      expect(controller.studySwitch?.start, isTrue);
      expect(alerts.shown, isEmpty);
    });

    test(
      'when another app holds it, Grindset knows and shows no tip',
      () async {
        controller.dispose();
        free = false;
        controller = await open();
        controller.earnedTimeEnabled = false;
        expect(controller.studyHotkeyRegistered, isFalse);
        await at(Duration.zero, source: _player);
        expect(controller.studySwitch?.start, isTrue);
        expect(alerts.shown, isEmpty);
        expect(await store.setting('study_tip_shown'), isNull);
      },
    );
  });
}
