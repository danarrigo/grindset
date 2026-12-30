import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/budget_warning.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/app_updates.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late LocalStore store;
  late AppController controller;
  late DateTime now;
  late bool permission;
  late bool exact;
  late bool failInitialize;
  late List<MethodCall> calls;
  Map<dynamic, dynamic>? scheduled;
  Completer<void>? scheduleGate;
  Completer<void>? scheduleArrived;
  Map<String, Object?>? launch;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    // The SDK also checks the real clock. Keep our controllable clock safely
    // ahead of it, and assert against exact relative deadlines, not wall dates.
    final wall = DateTime.now().toUtc();
    now = DateTime.utc(
      wall.year,
      wall.month,
      wall.day,
      wall.hour + 1,
      wall.minute,
      wall.second,
      123,
      456,
    );
    permission = true;
    exact = true;
    failInitialize = false;
    calls = [];
    scheduled = null;
    scheduleGate = null;
    scheduleArrived = null;
    launch = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'initialize':
              if (failInitialize) throw PlatformException(code: 'UNAVAILABLE');
              return true;
            case 'requestNotificationsPermission':
            case 'areNotificationsEnabled':
              return permission;
            case 'requestExactAlarmsPermission':
            case 'canScheduleExactNotifications':
              return exact;
            case 'cancel':
              scheduled = null;
              return null;
            case 'getNotificationAppLaunchDetails':
              return launch;
            case 'show':
              return null;
            case 'zonedSchedule':
              if (!(scheduleArrived?.isCompleted ?? true)) {
                scheduleArrived!.complete();
              }
              await scheduleGate?.future;
              scheduled = Map<dynamic, dynamic>.from(call.arguments as Map);
              return null;
            default:
              throw StateError(
                'Unexpected notification method: ${call.method}',
              );
          }
        });
    // Android forgets the press that opened its screen once Dart handled it.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, (call) async {
          if (call.method != 'launchHandled') {
            throw StateError('Unexpected Android request: ${call.method}');
          }
          launch = null;
          return null;
        });
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
      completionAlerts: CompletionAlerts(android: true, clock: () => now),
    );
    await controller.initialize(poll: false);
    calls.clear();
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('budget opt-in never requests exact-alarm permission or enables completion alerts', () async {
    await controller.setCompletionAlertsEnabled(false);
    calls.clear();
    await controller.setBudgetWarningsEnabled(true);
    expect(
      calls.any((c) => c.method == 'requestNotificationsPermission'),
      isTrue,
    );
    expect(
      calls.any(
        (c) =>
            c.method == 'requestExactAlarmsPermission' ||
            c.method == 'canScheduleExactNotifications',
      ),
      isFalse,
    );
    expect(controller.completionAlertsEnabled, isFalse);
  });
  test(
    'budget notifications use a separate ID and do not cancel the timer alarm',
    () async {
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setCompletionAlertsEnabled(true);
      final alarm = scheduled;
      calls.clear();
      await controller.completionAlerts!.showBudgetWarnings([
        const BudgetWarning(
          ruleId: 'a',
          name: 'A',
          used: Duration(minutes: 40),
          limit: Duration(minutes: 50),
        ),
      ]);
      expect(
        (calls.singleWhere((c) => c.method == 'show').arguments as Map)['id'],
        4303,
      );
      expect(
        calls.any((c) => c.method == 'cancel' || c.method == 'zonedSchedule'),
        isFalse,
      );
      expect(scheduled, alarm);
    },
  );
  // Source: the approved plan's update notice: one system notification with
  // Download update.
  test('the update notification offers the download and hears its press', () async {
    final alerts = controller.completionAlerts!;
    final heard = <(String, bool)>[];
    await alerts.bindUpdateActions(
      (version, {required download}) => heard.add((version, download)),
    );
    calls.clear();
    expect(
      await alerts.showUpdate(
        '1.7.0',
        AppRelease(version: '1.7.0', notes: '').downloadUrl(android: true),
      ),
      isTrue,
    );
    final shown = calls.singleWhere((c) => c.method == 'show').arguments as Map;
    expect(shown['title'], 'Grindset 1.7.0 is available');
    final action =
        ((shown['platformSpecifics'] as Map)['actions'] as List).single as Map;
    expect(action['title'], 'Download update');
    expect(action['showsUserInterface'], isTrue);

    // What Android sends back for the button, and for the notification itself.
    for (final (type, actionId) in [(1, action['id']), (0, null)]) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('didReceiveNotificationResponse', {
                'notificationId': shown['id'],
                'actionId': actionId,
                'payload': shown['payload'],
                'notificationResponseType': type,
              }),
            ),
            (_) {},
          );
    }
    expect(heard, [('1.7.0', true), ('1.7.0', false)]);
  });

  test('a blocked update notification is reported as not shown', () async {
    permission = false;
    expect(
      await controller.completionAlerts!.showUpdate(
        '1.7.0',
        AppRelease(version: '1.7.0', notes: '').downloadUrl(android: true),
      ),
      isFalse,
    );
    expect(calls.any((c) => c.method == 'show'), isFalse);
  });

  test('denied budget notifications report an on-screen fallback', () async {
    permission = false;
    final notice = await controller.completionAlerts!.showBudgetWarnings([
      const BudgetWarning(
        ruleId: 'a',
        name: 'A',
        used: Duration(minutes: 40),
        limit: Duration(minutes: 50),
      ),
    ]);
    expect(notice, contains('remain visible'));
    expect(calls.any((c) => c.method == 'show'), isFalse);
  });

  test('completion alerts are on until turned off and schedule the actual UTC deadline', () async {
    expect(controller.completionAlertsEnabled, isTrue);
    expect(await store.setting('completion_alerts_enabled'), isNull);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(controller.completionAlertsNotice, isNull);
    final alarm = DateTime.parse('${scheduled!['scheduledDateTime']}Z');
    expect(alarm.isBefore(controller.session!.end), isFalse);
    expect(
      alarm.difference(controller.session!.end),
      lessThan(const Duration(seconds: 1)),
    );
    expect(scheduled!['timeZoneName'], anyOf('UTC', 'Etc/UTC'));
    expect(scheduled!['title'], 'Focus done');
    expect(controller.completionAlertsNotice, isNull);
    expect(
      calls.any(
        (c) =>
            c.method == 'requestNotificationsPermission' ||
            c.method == 'requestExactAlarmsPermission',
      ),
      isFalse,
    );
  });

  test(
    'ending early cancels the pending deadline without a false completion',
    () async {
      await controller.setCompletionAlertsEnabled(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      calls.clear();
      now = now.add(const Duration(seconds: 1));
      await controller.endSession();
      expect(scheduled, isNull);
      expect(calls.where((c) => c.method == 'zonedSchedule'), isEmpty);
      expect(calls.where((c) => c.method == 'cancel'), hasLength(1));
    },
  );

  test(
    'disabling completion alerts cancels the alarm but does not stop the timer',
    () async {
      await controller.setCompletionAlertsEnabled(true);
      await controller.startSession(
        const Duration(minutes: 5),
        SessionPhase.rest,
      );
      expect(scheduled!['title'], 'Break over');
      await controller.setCompletionAlertsEnabled(false);
      expect(scheduled, isNull);
      expect(controller.session!.running(now), isTrue);
      expect(await store.setting('completion_alerts_enabled'), 'false');
    },
  );

  test('a paused focus session gets a reminder instead of its end', () async {
    await controller.setCompletionAlertsEnabled(true);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    now = now.add(const Duration(minutes: 5));
    await controller.pauseSession();
    final alarm = DateTime.parse('${scheduled!['scheduledDateTime']}Z');
    final due = controller.session!.end.add(CompletionAlerts.pauseReminder);
    expect(alarm.isBefore(due), isFalse);
    expect(alarm.difference(due), lessThan(const Duration(seconds: 1)));
    expect(scheduled!['title'], 'Focus is still paused');

    await controller.resumeSession();
    expect(scheduled!['title'], 'Focus done');
    final end = DateTime.parse('${scheduled!['scheduledDateTime']}Z');
    expect(
      end.difference(controller.session!.end),
      lessThan(const Duration(seconds: 1)),
    );

    now = now.add(const Duration(minutes: 1));
    await controller.pauseSession();
    expect(scheduled!['title'], 'Focus is still paused');
    await controller.endSession();
    expect(scheduled, isNull);
  });

  test('denied exact alarms use an explicitly delayed fallback', () async {
    exact = false;
    await controller.setCompletionAlertsEnabled(true);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(scheduled, isNotNull);
    expect(
      (scheduled!['platformSpecifics'] as Map)['scheduleMode'],
      'inexactAllowWhileIdle',
    );
    expect(controller.completionAlertsNotice, contains('delayed'));
  });

  test(
    'notification denial is visible and never prevents starting a timer',
    () async {
      permission = false;
      await controller.setCompletionAlertsEnabled(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      expect(scheduled, isNull);
      expect(controller.session!.running(now), isTrue);
      expect(controller.completionAlertsNotice, contains('blocked'));
    },
  );

  test(
    'a downloaded shared session replaces the local scheduled deadline',
    () async {
      await controller.setCompletionAlertsEnabled(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final local = (await controller.sharedState.pending(focusOnly: true))
          .single;
      await controller.sharedState.accept(
        local,
        applied: true,
        record: {
          'kind': 'focus',
          'id': 'active',
          'revision': 1,
          'value': local.value,
        },
      );
      now = now.add(const Duration(seconds: 5));
      final other = FocusSession(
        id: 'other',
        phase: SessionPhase.rest,
        start: now,
        end: now.add(const Duration(minutes: 5)),
      );
      await controller.sharedState.receive({
        'kind': 'focus',
        'id': 'active',
        'revision': 2,
        'value': other.toJson(),
      });
      await controller.reloadSharedState();
      expect(scheduled!['title'], 'Break over');
      final alarm = DateTime.parse('${scheduled!['scheduledDateTime']}Z');
      expect(alarm.isBefore(other.end), isFalse);
      expect(alarm.difference(other.end), lessThan(const Duration(seconds: 1)));
    },
  );

  test(
    'a restored enabled timer recreates its alarm without enabling tracking',
    () async {
      await controller.setCompletionAlertsEnabled(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final deadline = controller.session!.end;
      controller.dispose();
      controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
        completionAlerts: CompletionAlerts(android: true, clock: () => now),
      );
      scheduled = null;
      await controller.initialize(poll: false);
      expect(controller.completionAlertsEnabled, isTrue);
      expect(controller.session!.end, deadline);
      expect(scheduled, isNotNull);
      expect(controller.trackingEnabled, isFalse);
    },
  );

  test('a temporary OS initialization failure remains retryable', () async {
    controller.dispose();
    failInitialize = true;
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
      completionAlerts: CompletionAlerts(android: true, clock: () => now),
    );
    await controller.initialize(poll: false);
    expect(controller.completionAlertsNotice, contains('unavailable'));
    failInitialize = false;
    await controller.setCompletionAlertsEnabled(true);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(scheduled, isNotNull);
    expect(controller.completionAlertsNotice, isNull);
  });

  test('a shared session with a slightly ahead device clock still schedules its end', () async {
    await controller.setCompletionAlertsEnabled(true);
    final future = FocusSession(
      id: 'ahead-device',
      phase: SessionPhase.focus,
      start: now.add(const Duration(seconds: 2)),
      end: now.add(const Duration(minutes: 25)),
    );
    await controller.sharedState.receive({
      'kind': 'focus',
      'id': 'active',
      'revision': 1,
      'value': future.toJson(),
    });
    await controller.reloadSharedState();
    expect(scheduled, isNotNull);
  });

  test(
    'an early end during an in-flight schedule cannot resurrect an old alarm',
    () async {
      await controller.setCompletionAlertsEnabled(true);
      scheduleGate = Completer<void>();
      scheduleArrived = Completer<void>();
      final start = controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await scheduleArrived!.future;
      now = now.add(const Duration(seconds: 1));
      final end = controller.endSession();
      scheduleGate!.complete();
      await Future.wait([start, end]);
      expect(scheduled, isNull);
      expect(calls.last.method, 'cancel');
    },
  );

  Map<dynamic, dynamic> specifics() =>
      scheduled!['platformSpecifics'] as Map<dynamic, dynamic>;
  List<String?> buttons() => [
    for (final action in (specifics()['actions'] as List? ?? const []))
      (action as Map)['title'] as String?,
  ];

  Future<void> press(String? actionId, {String payload = 'timer'}) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('didReceiveNotificationResponse', {
              'notificationId': 4302,
              'actionId': actionId,
              'payload': payload,
              'notificationResponseType': actionId == null ? 0 : 1,
            }),
          ),
          (_) {},
        );
  }

  test('a saved off stays off', () async {
    await store.saveSetting('completion_alerts_enabled', 'false');
    controller.dispose();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
      completionAlerts: CompletionAlerts(android: true, clock: () => now),
    );
    await controller.initialize(poll: false);
    expect(controller.completionAlertsEnabled, isFalse);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(scheduled, isNull);
  });

  test('focus done says the whole session, with the part before a pause, '
      'and offers a break or more focus', () async {
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(scheduled!['title'], 'Focus done');
    expect(scheduled!['body'], '25 min focused.');
    expect(scheduled!['payload'], 'timer');
    expect(buttons(), ['Start break', 'Focus again']);
    expect(
      [
        for (final a in specifics()['actions'] as List)
          (a as Map)['showsUserInterface'],
      ],
      [true, true],
    );
    now = now.add(const Duration(minutes: 10));
    await controller.pauseSession();
    expect(scheduled!['title'], 'Focus is still paused');
    expect(scheduled!['payload'], 'timer');
    expect(buttons(), isEmpty);
    now = now.add(const Duration(minutes: 3));
    await controller.resumeSession();
    expect(
      controller.session!.end.difference(controller.session!.start),
      const Duration(minutes: 15),
    );
    expect(scheduled!['body'], '25 min focused.');
    expect(
      calls.where((c) => c.method == 'zonedSchedule'),
      hasLength(greaterThanOrEqualTo(3)),
    );
  });

  test('focus done names the earned minutes only when they count', () async {
    await controller.saveRule(
      ActivityRule(id: 'video', name: 'Video', sources: ['web:youtube.com']),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(scheduled!['body'], '25 min focused. You earned 5 min.');
    await controller.setEarnedTime(enabled: true, focusMinutes: 30);
    expect(scheduled!['body'], '25 min focused.');
    await controller.setEarnedTime(enabled: false, focusMinutes: 5);
    expect(scheduled!['body'], '25 min focused.');
  });

  test('a break offers Lock in, and with breaks off focus offers only more '
      'focus, updated while the timer runs', () async {
    await controller.startSession(
      const Duration(minutes: 5),
      SessionPhase.rest,
    );
    expect(scheduled!['title'], 'Break over');
    expect(scheduled!['body'], 'Ready to focus again?');
    expect(buttons(), ['Lock in']);
    now = now.add(const Duration(seconds: 1));
    await controller.endSession();
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(buttons(), ['Start break', 'Focus again']);
    await controller.setBreaksBetweenSessions(false);
    expect(await store.setting('session_breaks_enabled'), 'false');
    expect(buttons(), ['Focus again']);
    final cancels = calls.where((c) => c.method == 'cancel').length;
    await controller.setBreaksBetweenSessions(true);
    expect(buttons(), ['Start break', 'Focus again']);
    expect(calls.where((c) => c.method == 'cancel').length, cancels + 1);
  });

  test('a button starts its timer at once with the usual length; the notice '
      'itself, or a button during a session, only opens Grindset', () async {
    final heard = <SessionPhase?>[];
    await controller.completionAlerts!.bindTimerActions(heard.add);
    await press('timer_break');
    await press('timer_focus');
    await press(null);
    expect(heard, [SessionPhase.rest, SessionPhase.focus, null]);
    // Windows gives a button's arguments, or the notice's, as both.
    heard.clear();
    await press('timer_break', payload: 'timer_break');
    await press('timer_focus', payload: 'timer_focus');
    await press('timer', payload: 'timer');
    expect(heard, [SessionPhase.rest, SessionPhase.focus, null]);

    await controller.setPreferredMinutes(SessionPhase.rest, 7);
    expect(await controller.startFromNotice(SessionPhase.rest), isTrue);
    expect(controller.session!.phase, SessionPhase.rest);
    expect(controller.session!.start, now);
    expect(
      controller.session!.end.difference(controller.session!.start),
      const Duration(minutes: 7),
    );
    // An old notice pressed while a session runs starts nothing.
    final running = controller.session;
    expect(await controller.startFromNotice(SessionPhase.focus), isFalse);
    expect(controller.session, same(running));
    now = now.add(const Duration(seconds: 1));
    await controller.endSession();
    expect(await controller.startFromNotice(SessionPhase.focus), isTrue);
    expect(
      controller.session!.end.difference(controller.session!.start),
      const Duration(minutes: 25),
    );
    now = now.add(const Duration(minutes: 1));
    await controller.pauseSession();
    expect(await controller.startFromNotice(SessionPhase.focus), isFalse);
    expect(controller.pausedFocus, isNotNull);
  });

  test(
    'a button press that started the app is heard once, by the timer',
    () async {
      launch = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': 4302,
          'actionId': 'timer_focus',
          'payload': 'timer',
          'notificationResponseType': 1,
        },
      };
      final alerts = controller.completionAlerts!;
      final updates = <String>[];
      await alerts.bindUpdateActions(
        (version, {required download}) => updates.add(version),
      );
      final heard = <SessionPhase?>[];
      await alerts.bindTimerActions(heard.add);
      await alerts.bindTimerActions(heard.add);
      expect(heard, [SessionPhase.focus]);
      expect(updates, isEmpty);
    },
  );

  test('Lock in asks once, before the first session, when Android has not '
      'allowed what the notice needs', () async {
    permission = false;
    expect(await controller.shouldAskTimerPermission(), isTrue);
    calls.clear();
    await controller.answerTimerPermission(allow: false);
    expect(
      calls.any((c) => c.method == 'requestNotificationsPermission'),
      isFalse,
    );
    expect(await controller.shouldAskTimerPermission(), isFalse);
    await store.saveSetting('timer_permission_asked', '');
    permission = true;
    exact = false;
    expect(await controller.shouldAskTimerPermission(), isTrue);
    await controller.answerTimerPermission(allow: true);
    expect(
      calls.any((c) => c.method == 'requestNotificationsPermission'),
      isTrue,
    );
    expect(
      calls.any((c) => c.method == 'requestExactAlarmsPermission'),
      isTrue,
    );
    expect(await controller.shouldAskTimerPermission(), isFalse);
    // Not when timer notifications are off, or allowed.
    await store.saveSetting('timer_permission_asked', '');
    exact = true;
    expect(await controller.shouldAskTimerPermission(), isFalse);
    exact = false;
    await controller.setCompletionAlertsEnabled(false);
    expect(await controller.shouldAskTimerPermission(), isFalse);
  });

  test('a closed tab says why in whole sentences', () async {
    for (final reason in [AppController.noEarnedTime, 'Lock hours']) {
      await controller.completionAlerts!.showSiteClosed('youtube.com', reason);
    }
    expect(
      [
        for (final call in calls)
          if (call.method == 'show') (call.arguments as Map)['body'],
      ],
      [
        'No earned time left. Focus to earn more. Grindset closed the tab.',
        'Lock hours. Grindset closed the tab.',
      ],
    );
  });

  test('the block warning is its own high-importance notice', () async {
    final alerts = controller.completionAlerts!;
    expect(
      await alerts.showBlockWarning(
        'YouTube closes in 2 min',
        'Your earned time is almost gone.',
      ),
      isTrue,
    );
    final shown = calls.singleWhere((c) => c.method == 'show').arguments as Map;
    expect(shown['id'], 4309);
    expect(shown['title'], 'YouTube closes in 2 min');
    final android = shown['platformSpecifics'] as Map;
    expect(android['channelId'], 'grindset_block_warning');
    expect(android['importance'], Importance.high.value);
    calls.clear();
    permission = false;
    expect(
      await alerts.showBlockWarning('YouTube closes in 2 min', 'x'),
      isFalse,
    );
    expect(calls.any((c) => c.method == 'show'), isFalse);
  });
}
