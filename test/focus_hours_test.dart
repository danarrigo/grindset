import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/native_tracker.dart';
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

  final tuesdaySkip = ScheduleSkip(
    date: '2026-11-10',
    startMinute: 9 * 60,
    endMinute: 17 * 60,
  );
  final lunch = LockEvent(
    date: '2026-11-10',
    startMinute: 12 * 60,
    endMinute: 13 * 60,
  );

  test('a skipped date opens, and a one-off block locks', () async {
    await controller.setFocusHours(
      [weekdays],
      events: [lunch],
      skips: [tuesdaySkip],
    );
    expect(controller.restrictionForSource('web:game.test'), isNull);
    expect(controller.focusHoursEnd, isNull);
    expect(controller.focusHoursNextStart, 12 * 60);
    now = DateTime.utc(2026, 11, 10, 12, 30);
    expect(controller.restrictionForSource('web:game.test'), 'Lock hours');
    expect(controller.restrictionForSource('web:news.test'), isNull);
    expect(controller.focusHoursEnd, 13 * 60);
    final span = controller.blockSpan('web:game.test')!;
    expect(span.from, DateTime.utc(2026, 11, 10, 12));
    expect(span.until, DateTime.utc(2026, 11, 10, 13));
    now = DateTime.utc(2026, 11, 11, 10);
    expect(controller.inFocusHours, isTrue);
  });

  test('one-off blocks and skips are saved, shared and applied', () async {
    await controller.setFocusHours(
      [weekdays],
      events: [
        lunch,
        LockEvent(date: '2026-11-07', startMinute: 0, endMinute: 60),
      ],
      skips: [tuesdaySkip],
    );
    final shared = SharedState(store, clock: () => now);
    Future<Object?> sent() async =>
        (await shared.pending()).firstWhere((c) => c.id == 'focus_hours').value;
    final value = {
      'schedules': [weekdays.toJson()],
      // The one from last week is gone.
      'events': [lunch.toJson()],
      'skips': [tuesdaySkip.toJson()],
    };
    expect(await sent(), value);

    final reopened = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await reopened.initialize(poll: false);
    addTearDown(reopened.dispose);
    expect(reopened.lockSchedule.events.single.toJson(), lunch.toJson());
    expect(reopened.lockSchedule.skips.single.toJson(), tuesdaySkip.toJson());

    // Another device gets the same.
    final otherStore = LocalStore.memory();
    addTearDown(otherStore.close);
    final other = AppController(
      store: otherStore,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await other.initialize(poll: false);
    addTearDown(other.dispose);
    final incoming = SharedState(otherStore, clock: () => now);
    Future<void> receive(int revision, Object value) => incoming.receive({
      'kind': 'setting',
      'id': 'focus_hours',
      'revision': revision,
      'value': value,
    });
    await receive(1, value);
    await other.reloadSharedState();
    expect(other.lockSchedule.events.single.toJson(), lunch.toJson());
    expect(other.lockSchedule.skips.single.toJson(), tuesdaySkip.toJson());

    // An edit made by an older version has the weekly times only.
    await receive(2, {
      'schedules': [weekdays.toJson()],
    });
    await other.reloadSharedState();
    expect(other.focusHours, hasLength(1));
    expect(other.lockSchedule.events, isEmpty);
    expect(other.lockSchedule.skips, isEmpty);

    for (final bad in [
      {'schedules': <Object>[], 'events': 'none'},
      {
        'schedules': <Object>[],
        'events': [
          {'date': '2027-02-30', 'start_minute': 0, 'end_minute': 60},
        ],
      },
      {
        'schedules': <Object>[],
        'skips': [
          {'date': '2027-02-20', 'start_minute': 60, 'end_minute': 60},
        ],
      },
    ]) {
      await expectLater(receive(3, bad), throwsA(anything));
    }

    // Off: only the weekly times are kept.
    await controller.setFocusHours([]);
    expect(await sent(), {
      'schedules': [],
      'saved': [weekdays.toJson()],
    });
    expect(controller.lockHoursOn, isFalse);
    expect(await store.setting('focus_hours_events'), '[]');
    expect(await store.setting('focus_hours_skips'), '[]');
  });

  test('Lock hours can be on with one-off blocks alone', () async {
    await controller.setFocusHours([weekdays]);
    await controller.setFocusHours([], events: [lunch]);
    expect(controller.lockHoursOn, isTrue);
    expect(controller.focusHoursSaved, isEmpty);
    final change = (await SharedState(
      store,
      clock: () => now,
    ).pending()).firstWhere((c) => c.id == 'focus_hours');
    expect(change.value, {
      'schedules': [],
      'saved': [],
      'events': [lunch.toJson()],
    });
    now = DateTime.utc(2026, 11, 10, 13);
    expect(controller.lockHoursOn, isFalse);
  });

  test('signing in shares one-off blocks and skips made before', () async {
    await controller.setFocusHours(
      [weekdays],
      events: [lunch],
      skips: [tuesdaySkip],
    );
    await store.customStatement('DELETE FROM sync_outbox');
    await store.customStatement(
      "DELETE FROM settings WHERE key='shared_seeded'",
    );
    final shared = SharedState(store, clock: () => now);
    await shared.seed();
    final change = (await shared.pending()).firstWhere(
      (c) => c.id == 'focus_hours',
    );
    expect(change.value, {
      'schedules': [weekdays.toJson()],
      'events': [lunch.toJson()],
      'skips': [tuesdaySkip.toJson()],
    });
  });

  test('there is a limit to one-off blocks', () async {
    await expectLater(
      controller.setFocusHours([], events: List.filled(129, lunch)),
      throwsArgumentError,
    );
    await controller.setFocusHours([], events: List.filled(128, lunch));
  });
}
