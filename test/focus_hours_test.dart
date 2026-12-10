import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/focus_hours_dialog.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  // Tuesday 2026-11-10, 10:00 UTC.
  var now = DateTime.utc(2026, 11, 10, 10);
  late LocalStore store;
  late AppController controller;
  final weekdays = ScheduleWindow(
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
    // An hour of focus earlier today: 12 earned minutes.
    controller.history = [
      FocusSession(
        id: 'earlier',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 8),
        end: DateTime.utc(2026, 11, 10, 9),
      ),
    ];
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.saveRule(
      ActivityRule(
        id: 'news',
        name: 'News',
        sources: ['web:news.test'],
        focusBlock: false,
      ),
    );
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });

  test('during Focus hours, rules that block while focusing are on', () async {
    expect(controller.restrictionForSource('web:game.test'), isNull);
    await controller.setFocusHours([weekdays]);
    expect(controller.restrictionForSource('web:game.test'), 'Lock hours');
    expect(controller.focusHoursEnd, 17 * 60);
    // A rule that does not block while focusing is untouched.
    expect(controller.restrictionForSource('web:news.test'), isNull);
    // Outside the hours, nothing is blocked.
    now = DateTime.utc(2026, 11, 10, 18);
    expect(controller.restrictionForSource('web:game.test'), isNull);
    now = DateTime.utc(2026, 11, 14, 10); // Saturday
    // Earned minutes reset each day; focus on Saturday too.
    controller.history = [
      ...controller.history,
      FocusSession(
        id: 'saturday',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 14, 8),
        end: DateTime.utc(2026, 11, 14, 9),
      ),
    ];
    expect(controller.restrictionForSource('web:game.test'), isNull);
  });

  test('Focus hours are saved, shared, and turned off with no times', () async {
    await controller.setFocusHours([weekdays]);
    final shared = SharedState(store, clock: () => now);
    final change = (await shared.pending()).firstWhere(
      (c) => c.id == 'focus_hours',
    );
    expect(change.kind, 'setting');
    expect(change.value, {
      'schedules': [weekdays.toJson()],
    });

    final reopened = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await reopened.initialize(poll: false);
    addTearDown(reopened.dispose);
    expect(reopened.focusHours.single.toJson(), weekdays.toJson());

    await controller.setFocusHours([]);
    expect(controller.focusHours, isEmpty);
    expect(controller.restrictionForSource('web:game.test'), isNull);
  });

  test(
    'turned-off Focus hours keep their times here and on other devices',
    () async {
      await controller.setFocusHours([weekdays]);
      await controller.setFocusHours([]);
      expect(controller.focusHoursSaved.single.toJson(), weekdays.toJson());
      final shared = SharedState(store, clock: () => now);
      final change = (await shared.pending()).firstWhere(
        (c) => c.id == 'focus_hours',
      );
      expect(change.value, {
        'schedules': [],
        'saved': [weekdays.toJson()],
      });

      final reopened = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await reopened.initialize(poll: false);
      addTearDown(reopened.dispose);
      expect(reopened.focusHours, isEmpty);
      expect(reopened.focusHoursSaved.single.toJson(), weekdays.toJson());

      // Uploaded; another device then changes the times and turns them off.
      await store.customStatement('DELETE FROM sync_outbox');
      final saturday = ScheduleWindow(
        weekdays: [6],
        startMinute: 13 * 60,
        endMinute: 15 * 60,
      );
      await shared.receive({
        'kind': 'setting',
        'id': 'focus_hours',
        'revision': 5,
        'value': {
          'schedules': [],
          'saved': [saturday.toJson()],
        },
      });
      await controller.reloadSharedState();
      expect(controller.focusHours, isEmpty);
      expect(controller.focusHoursSaved.single.toJson(), saturday.toJson());

      // An older version turning them off sends no times; keep the known ones.
      await shared.receive({
        'kind': 'setting',
        'id': 'focus_hours',
        'revision': 6,
        'value': {'schedules': []},
      });
      await controller.reloadSharedState();
      expect(controller.focusHoursSaved.single.toJson(), saturday.toJson());
    },
  );

  test('Focus hours set on another device apply here', () async {
    final shared = SharedState(store, clock: () => now);
    await shared.receive({
      'kind': 'setting',
      'id': 'focus_hours',
      'revision': 3,
      'value': {
        'schedules': [weekdays.toJson()],
      },
    });
    await controller.reloadSharedState();
    expect(controller.restrictionForSource('web:game.test'), 'Lock hours');
    await expectLater(
      shared.receive({
        'kind': 'setting',
        'id': 'focus_hours',
        'revision': 4,
        'value': {
          'schedules': [
            {
              'weekdays': [9],
              'start_minute': 0,
              'end_minute': 60,
            },
          ],
        },
      }),
      throwsA(anything),
    );
  });

  testWidgets('the Focus hours screen edits times and names the rules', (
    tester,
  ) async {
    List<ScheduleWindow>? result;
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              opened = true;
              result = await showDialog<List<ScheduleWindow>>(
                context: context,
                builder: (_) => const FocusHoursDialog(
                  windows: [],
                  timezone: 'Asia/Jakarta',
                  focusRules: ['Games', 'Social media'],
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
    expect(find.text('Blocks Games and Social media.'), findsOneWidget);
    expect(find.text('Add more times'), findsNothing);
    await tester.tap(find.text('Use Lock hours'));
    await tester.pumpAndSettle();
    expect(find.text('Times use Asia/Jakarta.'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(result!.single.toJson(), weekdays.toJson());

    // Turning it off saves no times.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isEmpty);
  });
}
