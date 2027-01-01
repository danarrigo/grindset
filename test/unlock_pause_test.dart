import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/unlock_pause_dialog.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Alerts extends CompletionAlerts {
  _Alerts() : super(android: false);
  final shown = <String>[];
  @override
  Future<void> showPass(String name, int minutes, DateTime until) async =>
      shown.add('$name $minutes ${until.toIso8601String()}');
}

void main() {
  setUpAll(tzdata.initializeTimeZones);
  // Tuesday 2026-11-10, 10:00 UTC: inside Focus hours (9:00-17:00).
  late DateTime now;
  late LocalStore store;
  late AppController controller;
  final hours = ScheduleWindow(
    weekdays: [1, 2, 3, 4, 5],
    startMinute: 9 * 60,
    endMinute: 17 * 60,
  );

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.setFocusHours([hours]);
    // An hour of focus earlier today: 12 earned minutes.
    controller.history = [
      FocusSession(
        id: 'earlier',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 8),
        end: DateTime.utc(2026, 11, 10, 9),
      ),
    ];
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });

  test('a pause or break saved by an older version is ignored', () async {
    await store.saveSetting('unlock_pause', '300');
    await store.saveSetting(
      'break_until',
      now.add(const Duration(minutes: 15)).toIso8601String(),
    );
    final upgraded = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(upgraded.dispose);
    await upgraded.initialize(poll: false);
    expect(upgraded.restrictionForSource('web:game.test'), 'Lock hours');
    await upgraded.deleteRule('games');
    expect(upgraded.rules, isEmpty);
  });

  test('time from the AI is announced and counted down', () async {
    final alerts = _Alerts();
    final phone = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
      completionAlerts: alerts,
    );
    addTearDown(phone.dispose);
    await phone.initialize(poll: false);
    phone.askAi = ({
      required what,
      required because,
      required reason,
      required localTime,
      required source,
      required forPass,
    }) async => (allow: true, message: 'Okay.', minutes: 10);
    await phone.requestPass('web:game.test', name: 'game.test', reason: 'Raid');
    expect(alerts.shown, ['game.test 10 2026-11-10T10:10:00.000Z']);
    // The extension's icon counts down the site's minutes.
    expect(phone.websiteRestrictions()['passes'], [
      {'domain': 'game.test', 'until': '2026-11-10T10:10:00.000Z'},
    ]);
    now = now.add(const Duration(minutes: 11));
    expect(phone.websiteRestrictions()['passes'], isEmpty);
  });

  test('focus earns one minute per five focused, until midnight', () async {
    final phone = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(phone.dispose);
    await phone.initialize(poll: false);
    expect(phone.earnedLeft, 0);
    await phone.startSession(const Duration(minutes: 25), SessionPhase.focus);
    now = now.add(const Duration(minutes: 12));
    expect(phone.earnedToday, 2);
    now = now.add(const Duration(minutes: 13));
    expect(phone.earnedLeft, 5);
    now = now.add(const Duration(days: 1));
    expect(phone.earnedLeft, 0);
  });

  test(
    'an AI can open one blocked site for a few minutes, even in strict mode',
    () async {
      await controller.saveRule(
        ActivityRule(
          id: 'social',
          name: 'Social',
          sources: ['web:linkedin.com', 'web:youtube.com'],
        ),
      );
      await controller.setStrictMode(true);
      final asked = <String>[];
      UnlockVerdict answer = (
        allow: false,
        message: 'That can wait.',
        minutes: null,
      );
      UnlockVerdict? verdict;
      Future<UnlockVerdict> ask(String reason) => controller.requestPass(
        'web:linkedin.com',
        name: 'linkedin.com',
        reason: reason,
      );

      // Without an AI there is no way in.
      expect(controller.canAskForPass('web:linkedin.com'), isFalse);
      verdict = await ask('A recruiter messaged me');
      expect(verdict.allow, isFalse);

      controller.askAi =
          ({
            required what,
            required because,
            required reason,
            required localTime,
            required source,
            required forPass,
          }) async {
            asked.add('$what / $because / $reason / $localTime');
            return answer;
          };
      verdict = await ask('Bored');
      expect(verdict.message, 'That can wait.');
      expect(controller.restrictionForSource('web:linkedin.com'), 'Lock hours');

      answer = (allow: true, message: 'Okay.', minutes: 90);
      verdict = await ask('A recruiter messaged me');
      expect(asked.last, contains('open linkedin.com /'));
      expect(asked.last, contains('during Lock hours'));
      expect(asked.last, contains('Tue 10:00'));
      // Never longer than 60 minutes, whatever the AI says.
      expect(verdict.minutes, 60);
      expect(controller.restrictionForSource('web:linkedin.com'), isNull);
      expect(controller.restrictionForSource('web:www.linkedin.com'), isNull);
      // Only that site: the rest of the rule, and other rules, stay blocked.
      expect(controller.restrictionForSource('web:youtube.com'), 'Lock hours');
      expect(controller.restrictionForSource('web:game.test'), 'Lock hours');
      controller.trackingEnabled = true;
      expect(
        (controller.websiteRestrictions()['blocked'] as List).map(
          (e) => (e as Map)['domain'],
        ),
        unorderedEquals(['youtube.com', 'game.test']),
      );

      // It survives a restart, then ends on time.
      final reopened = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await reopened.initialize(poll: false);
      expect(reopened.restrictionForSource('web:linkedin.com'), isNull);
      reopened.dispose();
      now = now.add(const Duration(minutes: 59));
      expect(controller.restrictionForSource('web:linkedin.com'), isNull);
      now = now.add(const Duration(minutes: 1));
      expect(controller.restrictionForSource('web:linkedin.com'), 'Lock hours');

      // Nothing to ask for once nothing blocks it.
      now = DateTime.utc(2026, 11, 10, 18);
      expect(controller.canAskForPass('web:linkedin.com'), isFalse);
    },
  );

  test('the block screen knows what blocks it and until when', () async {
    // Focus hours 9:00-17:00 (UTC here), and it is 10:00.
    final hoursSpan = controller.blockSpan('web:game.test')!;
    expect(hoursSpan.label, 'Lock hours');
    expect(hoursSpan.from, DateTime.utc(2026, 11, 10, 9));
    expect(hoursSpan.until, DateTime.utc(2026, 11, 10, 17));

    // Overnight 22:00-06:00, seen after midnight, began the day before.
    final night = ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5, 6, 7],
      startMinute: 22 * 60,
      endMinute: 6 * 60,
    );
    expect(night.span(DateTime.utc(2026, 11, 11, 2), controller.location), (
      DateTime.utc(2026, 11, 10, 22),
      DateTime.utc(2026, 11, 11, 6),
    ));
    expect(night.span(DateTime.utc(2026, 11, 10, 23), controller.location), (
      DateTime.utc(2026, 11, 10, 22),
      DateTime.utc(2026, 11, 11, 6),
    ));
    expect(
      night.span(DateTime.utc(2026, 11, 10, 12), controller.location),
      isNull,
    );

    // A focus session wins over Focus hours while it runs.
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    final sessionSpan = controller.blockSpan('web:game.test')!;
    expect(sessionSpan.label, 'Focus session');
    expect(sessionSpan.until, now.add(const Duration(minutes: 25)));

    // Nothing blocks it in the evening.
    now = DateTime.utc(2026, 11, 10, 18);
    expect(controller.blockSpan('web:game.test'), isNull);
  });

  testWidgets('the AI says no with a reason, then yes to a better one', (
    tester,
  ) async {
    final asked = <String>[];
    var allow = false;
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<String>(
                context: context,
                builder: (_) => UnlockPauseDialog(
                  what: 'open game.test',
                  because: 'during your focus session',
                  opened: (minutes) => (
                    title: 'game.test is open',
                    detail: 'For $minutes min.',
                    action: 'Done',
                  ),
                  judge: (reason) async {
                    asked.add(reason);
                    return allow
                        ? (allow: true, message: 'Okay, go ahead.', minutes: 10)
                        : (
                            allow: false,
                            message: 'A video can wait.',
                            minutes: null,
                          );
                  },
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Bored',
    );
    await tester.pump();
    await tester.tap(find.text('Ask AI'));
    await tester.pump();
    expect(find.text('A video can wait.'), findsOneWidget);

    allow = true;
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Teacher sent the lesson video',
    );
    await tester.pump();
    await tester.tap(find.text('Ask AI'));
    await tester.pumpAndSettle();
    expect(find.text('game.test is open'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('unlock-open')));
    await tester.pumpAndSettle();
    expect(result, 'Teacher sent the lesson video');
    expect(asked, ['Bored', 'Teacher sent the lesson video']);
  });

  testWidgets('without an answer from the AI, it stays locked', (tester) async {
    String? result = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<String>(
                context: context,
                builder: (_) => UnlockPauseDialog(
                  what: 'open game.test',
                  because: 'during Lock hours',
                  judge: (_) async => throw Exception('offline'),
                  opened: (_) => (title: '', detail: '', action: ''),
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('unlock-reason')), 'Call');
    await tester.pump();
    await tester.tap(find.text('Ask AI'));
    await tester.pump();
    expect(find.byKey(const ValueKey('unlock-verdict')), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Never mind'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('the reason shows how many characters are left near the limit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<String>(
              context: context,
              builder: (_) => UnlockPauseDialog(
                what: 'open game.test',
                because: 'during Lock hours',
                judge: (_) async => (allow: false, message: '', minutes: null),
                opened: (_) => (title: '', detail: '', action: ''),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final reason = find.byKey(const ValueKey('unlock-reason'));
    await tester.enterText(reason, 'a' * 99);
    await tester.pump();
    expect(find.text('99/120'), findsNothing);
    await tester.enterText(reason, 'a' * 100);
    await tester.pump();
    expect(find.text('100/120'), findsOneWidget);
  });

  test('an export leaves out old reasons an older version saved', () async {
    await store.saveSetting(
      'unlock_log',
      jsonEncode([
        {
          'at': now.subtract(const Duration(days: 8)).toIso8601String(),
          'reason': 'Doorbell',
        },
        {'at': now.toIso8601String(), 'reason': 'Doctor'},
      ]),
    );
    final directory = Directory.systemTemp.createTempSync('grindset-unlocks-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/export.json');
    await store.exportTo(file, exportedAt: now);
    final settings =
        (jsonDecode(file.readAsStringSync()) as Map)['settings'] as Map;
    expect(settings['unlock_log'], contains('Doctor'));
    expect(settings['unlock_log'], isNot(contains('Doorbell')));
    expect(await store.setting('unlock_log'), contains('Doorbell'));
  });
}
