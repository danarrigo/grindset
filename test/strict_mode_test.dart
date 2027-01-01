import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_profile.dart';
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
  final games = ActivityRule(
    id: 'games',
    name: 'Games',
    sources: ['web:game.test', 'web:play.test'],
    dailyMinutes: 30,
  );
  final locked = isA<StrictModeLocked>();

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.saveRule(games);
    await controller.setStrictMode(true);
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });

  test('a stricter rule is one that blocks at least as much', () {
    ActivityRule edit(Map<String, Object?> change) =>
        ActivityRule.fromJson({...games.toJson(), ...change});
    expect(isStricter(games, edit({'name': 'Gaming'})), isTrue);
    expect(isStricter(games, edit({'daily_minutes': 15})), isTrue);
    expect(
      isStricter(
        games,
        edit({
          'sources': ['web:game.test', 'web:play.test', 'web:more.test'],
        }),
      ),
      isTrue,
    );
    expect(isStricter(games, edit({'daily_minutes': 60})), isFalse);
    expect(isStricter(games, edit({'daily_minutes': null})), isFalse);
    expect(isStricter(games, edit({'focus_block': false})), isFalse);
    expect(
      isStricter(
        games,
        edit({
          'sources': ['web:game.test'],
        }),
      ),
      isFalse,
    );
  });

  // An hour of focus earlier today: 12 earned minutes.
  final earlierFocus = FocusSession(
    id: 'earlier',
    phase: SessionPhase.focus,
    start: DateTime.utc(2026, 11, 10, 8),
    end: DateTime.utc(2026, 11, 10, 9),
  );

  test('unlocked, everything can change', () async {
    controller.history = [earlierFocus];
    expect(controller.strictLock, isNull);
    expect(controller.earnedLock, isNull);
    await controller.saveRule(
      ActivityRule.fromJson({...games.toJson(), 'daily_minutes': 60}),
    );
    await controller.deleteRule('games');
    await controller.setStrictMode(false);
    expect(controller.strictMode, isFalse);
  });

  test(
    'with no earned time left, earned time and its rules only get stricter',
    () async {
      final log = ActivityRule(
        id: 'log',
        name: 'Log',
        sources: ['web:log.test'],
        focusBlock: false,
      );
      await controller.saveRule(log);
      expect(controller.strictLock, isNull);
      expect(controller.earnedLock, 'while no earned time is left');

      await expectLater(
        controller.saveRule(
          ActivityRule.fromJson({...games.toJson(), 'daily_minutes': 60}),
        ),
        throwsA(locked),
      );
      await expectLater(controller.deleteRule('games'), throwsA(locked));
      await expectLater(
        controller.setEarnedTime(enabled: false, focusMinutes: 5),
        throwsA(locked),
      );
      await expectLater(
        controller.setEarnedTime(enabled: true, focusMinutes: 4),
        throwsA(locked),
      );
      await expectLater(controller.setStrictMode(false), throwsA(locked));
      expect(
        () => controller.setStrictMode(false),
        throwsA(
          predicate(
            (e) => e.toString() == 'Strict mode: you can\'t turn off strict mode while no earned time is left.',
          ),
        ),
      );

      // Stricter changes, and rules that only track, still go through.
      await controller.saveRule(
        ActivityRule.fromJson({...games.toJson(), 'daily_minutes': 15}),
      );
      await controller.setEarnedTime(enabled: true, focusMinutes: 6);
      await controller.deleteRule('log');

      // Earning a minute unlocks it.
      controller.history = [earlierFocus];
      expect(controller.earnedLock, isNull);
      await controller.deleteRule('games');
      expect(controller.rules, isEmpty);
    },
  );

  test('with no earned time left, the timezone stays', () async {
    expect(controller.strictLock, isNull);
    expect(controller.earnedLock, 'while no earned time is left');
    await expectLater(
      controller.setTimezone('Pacific/Pago_Pago'),
      throwsA(
        predicate(
          (e) => e.toString() == 'Strict mode: you can\'t change the timezone while no earned time is left.',
        ),
      ),
    );
    expect(controller.timezone, 'UTC');
    expect(await store.setting('timezone'), 'UTC');

    // Another device's timezone still arrives.
    final own = (await controller.sharedState.pending()).where(
      (c) => c.id == 'timezone',
    );
    expect(own, isEmpty);
    await controller.sharedState.receive({
      'kind': 'setting',
      'id': 'timezone',
      'revision': 9,
      'value': {'timezone': 'Asia/Tokyo'},
    });
    await controller.reloadSharedState();
    expect(controller.timezone, 'Asia/Tokyo');

    // Earning a minute unlocks it.
    controller.history = [
      FocusSession(
        id: 'today',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 8),
        end: DateTime.utc(2026, 11, 10, 9),
      ),
    ];
    expect(controller.earnedLock, isNull);
    await controller.setTimezone('Europe/Paris');
    expect(controller.timezone, 'Europe/Paris');
  });

  test(
    'choosing the timezone already set does nothing, locked or not',
    () async {
      var synced = 0;
      controller.onSharedChange = () => synced++;
      await controller.setTimezone('UTC');
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      synced = 0;
      expect(controller.strictLock, isNotNull);
      await controller.setTimezone('UTC');
      expect(synced, 0);
      expect(
        (await controller.sharedState.pending()).where(
          (c) => c.id == 'timezone',
        ),
        isEmpty,
      );
    },
  );

  test('with no earned time left, past use cannot be marked as study', () async {
    await store.putUsage(
      UsageInterval(
        id: 'played',
        deviceId: controller.deviceId,
        source: 'web:game.test',
        start: DateTime.utc(2026, 11, 10, 9),
        end: DateTime.utc(2026, 11, 10, 9, 10),
      ),
    );
    await controller.reloadUsage();
    expect(controller.strictLock, isNull);
    expect(controller.earnedLock, 'while no earned time is left');
    await expectLater(
      controller.markStudy(
        'web:game.test',
        DateTime.utc(2026, 11, 10, 9),
        DateTime.utc(2026, 11, 10, 9, 10),
      ),
      throwsA(locked),
    );
    expect(await store.studyPeriods(), isEmpty);

    controller.history = [earlierFocus];
    expect(
      await controller.markStudy(
        'web:game.test',
        DateTime.utc(2026, 11, 10, 9),
        DateTime.utc(2026, 11, 10, 9, 10),
      ),
      isTrue,
    );
  });

  test(
    'with no earned time left, switching focus profiles opens nothing',
    () async {
      await controller.saveRule(
        ActivityRule(id: 'chat', name: 'Chat', sources: ['web:chat.test']),
      );
      expect(controller.rules.firstWhere((r) => r.id == 'chat').gatesEarnedTime, isTrue);
      await controller.saveFocusProfile(
        FocusProfile(id: 'games-only', name: 'Games only', ruleIds: ['games']),
      );
      expect(controller.earnedLock, 'while no earned time is left');

      await controller.applyFocusProfile('games-only');
      final chat = controller.rules.firstWhere((r) => r.id == 'chat');
      expect(chat.focusBlock, isFalse);
      expect(chat.gatesEarnedTime, isTrue);
      expect(
        controller.restrictionForSource('web:chat.test'),
        AppController.noEarnedTime,
      );
      await expectLater(controller.deleteRule('chat'), throwsA(locked));
    },
  );

  test('without strict mode, no earned time left locks nothing', () async {
    controller.history = [earlierFocus];
    await controller.setStrictMode(false);
    controller.history = [];
    expect(controller.outOfEarnedTime, isTrue);
    expect(controller.earnedLock, isNull);
    await controller.setEarnedTime(enabled: false, focusMinutes: 5);
    await controller.deleteRule('games');
  });

  test('with no earned time left, tracking goes on and the device is not '
      'reset', () async {
    controller.history = [earlierFocus];
    await store.saveSetting('tracking_enabled', 'true');
    controller.trackingEnabled = true;
    controller.history = [];
    expect(controller.strictLock, isNull);
    expect(controller.earnedLock, 'while no earned time is left');
    await expectLater(controller.disableTracking(), throwsA(locked));
    await expectLater(controller.prepareForReset(), throwsA(locked));
    expect(controller.trackingEnabled, isTrue);
    expect(await store.setting('tracking_enabled'), 'true');
    // Android stopping it, and a deleted account, are not asked.
    await controller.disableTracking(notifyNative: false);
    expect(controller.trackingEnabled, isFalse);
    controller.accountDeleted = true;
    await controller.prepareForReset();
  });

  test('during a focus session nothing can be loosened', () async {
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    expect(controller.strictLock, 'during your focus session');
    await expectLater(controller.endSession(), throwsA(locked));
    await expectLater(controller.deleteRule('games'), throwsA(locked));
    await expectLater(
      controller.saveRule(
        ActivityRule.fromJson({...games.toJson(), 'daily_minutes': 60}),
      ),
      throwsA(locked),
    );
    await expectLater(controller.setStrictMode(false), throwsA(locked));
    await expectLater(controller.disableTracking(), throwsA(locked));
    await expectLater(controller.prepareForReset(), throwsA(locked));
    // Stricter is fine.
    await controller.saveRule(
      ActivityRule.fromJson({...games.toJson(), 'daily_minutes': 10}),
    );
    expect(controller.rules.single.dailyMinutes, 10);
    // When the session is over, it unlocks.
    now = now.add(const Duration(minutes: 26));
    expect(controller.strictLock, isNull);
    await controller.deleteRule('games');
  });


  test(
    'a reached daily limit locks without covering Android uninstall screens',
    () async {
      await store.putUsage(
        UsageInterval(
          id: 'u',
          deviceId: controller.deviceId,
          source: 'web:game.test',
          start: now.subtract(const Duration(minutes: 31)),
          end: now,
        ),
      );
      await controller.reloadUsage();
      expect(controller.strictLock, 'while a daily limit is reached');
      await expectLater(controller.deleteRule('games'), throwsA(locked));
      expect(
        controller.restrictionForSource('android:com.android.packageinstaller'),
        isNull,
      );
    },
  );

  test('Focus hours can grow or widen but not shrink while locked', () async {
    final weekdays = ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5],
      startMinute: 9 * 60,
      endMinute: 17 * 60,
    );
    await controller.setFocusHours([weekdays]);
    expect(controller.strictLock, 'during Lock hours');
    final weekend = ScheduleWindow(
      weekdays: [6, 7],
      startMinute: 9 * 60,
      endMinute: 12 * 60,
    );
    await controller.setFocusHours([weekdays, weekend]);
    // Widening an existing window blocks strictly more time and is allowed.
    final wider = ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5],
      startMinute: 8 * 60,
      endMinute: 18 * 60,
    );
    await controller.setFocusHours([wider, weekend]);
    // Overlapping windows report the latest end time.
    final shorter = ScheduleWindow(
      weekdays: [2],
      startMinute: 9 * 60,
      endMinute: 12 * 60,
    );
    await controller.setFocusHours([shorter, wider, weekend]);
    expect(controller.focusHoursEnd, 18 * 60);
    // Overnight window containment works too.
    expect(
      coversWindows(
        [
          ScheduleWindow(
            weekdays: [1, 2, 3, 4, 5],
            startMinute: 21 * 60,
            endMinute: 7 * 60,
          ),
        ],
        [
          ScheduleWindow(
            weekdays: [1, 2, 3, 4, 5],
            startMinute: 22 * 60,
            endMinute: 6 * 60,
          ),
        ],
      ),
      isTrue,
    );
    await expectLater(controller.setFocusHours([weekend]), throwsA(locked));
    await expectLater(controller.setFocusHours([]), throwsA(locked));
  });

  test('locked blocks cannot be skipped, moved or shortened for a day', () async {
    final weekdays = ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5],
      startMinute: 9 * 60,
      endMinute: 17 * 60,
    );
    final once = LockEvent(
      date: '2026-12-26',
      startMinute: 9 * 60,
      endMinute: 12 * 60,
    );
    LockEvent on(DateTime day, int start, int end) => LockEvent(
      date: dateKey(day),
      startMinute: start * 60,
      endMinute: end * 60,
    );
    ScheduleSkip skip(DateTime day) => ScheduleSkip(
      date: dateKey(day),
      startMinute: 9 * 60,
      endMinute: 17 * 60,
    );
    await controller.setFocusHours([weekdays]);
    expect(controller.strictLock, 'during Lock hours');
    await controller.setFocusHours([weekdays], events: [once]);
    final tomorrow = now.add(const Duration(days: 1));
    final later = now.add(const Duration(days: 70));
    for (final day in [now, tomorrow, later]) {
      await expectLater(
        controller.setFocusHours([weekdays], events: [once], skips: [skip(day)]),
        throwsA(locked),
      );
      await expectLater(
        controller.setFocusHours(
          [weekdays],
          events: [once, on(day, 9, 16)],
          skips: [skip(day)],
        ),
        throwsA(locked),
      );
      // Longer on that day is fine.
      await controller.setFocusHours(
        [weekdays],
        events: [once, on(day, 8, 18)],
        skips: [skip(day)],
      );
      controller.strictMode = false;
      await controller.setFocusHours([weekdays], events: [once]);
      controller.strictMode = true;
    }
    await expectLater(controller.setFocusHours([weekdays]), throwsA(locked));
    expect(controller.lockSchedule.events.single.toJson(), once.toJson());
    expect(controller.lockSchedule.skips, isEmpty);
  });

  test('strict mode is shared with the account\'s devices', () async {
    final shared = SharedState(store, clock: () => now);
    final change = (await shared.pending()).firstWhere(
      (c) => c.id == 'strict_mode',
    );
    expect(change.value, {'enabled': true});

    // Another device turns it off; a device with no unsent edits follows.
    final other = LocalStore.memory();
    addTearDown(other.close);
    final device = AppController(
      store: other,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await device.initialize(poll: false);
    addTearDown(device.dispose);
    final incoming = SharedState(other, clock: () => now);
    await incoming.receive({
      'kind': 'setting',
      'id': 'strict_mode',
      'revision': 4,
      'value': {'enabled': true},
    });
    await device.reloadSharedState();
    expect(device.strictMode, isTrue);
    await incoming.receive({
      'kind': 'setting',
      'id': 'strict_mode',
      'revision': 5,
      'value': {'enabled': false},
    });
    await device.reloadSharedState();
    expect(device.strictMode, isFalse);
    await expectLater(
      incoming.receive({
        'kind': 'setting',
        'id': 'strict_mode',
        'revision': 6,
        'value': {'enabled': 'yes'},
      }),
      throwsA(anything),
    );
  });

  test('the message reads as a sentence', () async {
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    await expectLater(
      controller.deleteRule('games'),
      throwsA(
        predicate(
          (e) => e.toString() == 'Strict mode: you can\'t delete a rule during your focus session.',
        ),
      ),
    );
  });
}
