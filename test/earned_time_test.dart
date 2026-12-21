// Source: "an app in any rule basically needs to be earned to be able to
// used ... even if rule is 1 hr and i still have 1 hr left i cant use".
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/earned_balance.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  // Tuesday 2026-11-10, 10:00 UTC.
  late DateTime now;
  late LocalStore store;
  late AppController c;
  var ids = 0;

  Future<void> use(
    String source,
    int fromMinute,
    int minutes, {
    String device = 'pc',
  }) async {
    final start = DateTime.utc(2026, 11, 10, 0, fromMinute);
    await store.putUsage(
      UsageInterval(
        id: 'u${ids++}',
        deviceId: device,
        source: source,
        start: start,
        end: start.add(Duration(minutes: minutes)),
      ),
    );
    await c.reloadUsage();
  }

  void focused(int minutes) {
    final start = c.history.isEmpty
        ? DateTime.utc(2026, 11, 10, 1)
        : c.history.last.end;
    c.history = [
      ...c.history,
      FocusSession(
        id: 'f${ids++}',
        phase: SessionPhase.focus,
        start: start,
        end: start.add(Duration(minutes: minutes)),
      ),
    ];
  }

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    store = LocalStore.memory();
    c = AppController(store: store, tracker: NativeTracker(), clock: () => now);
    await c.initialize(poll: false);
    await c.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com', 'android:com.google.android.youtube'],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    await c.saveRule(
      ActivityRule(
        id: 'work',
        name: 'Work',
        sources: ['web:docs.test'],
        focusBlock: false,
      ),
    );
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });

  test(
    'a rule with its whole hour left stays shut until time is earned',
    () async {
      expect(
        c.restrictionForSource('web:youtube.com'),
        AppController.noEarnedTime,
      );
      expect(
        c.restrictionForSource('android:com.google.android.youtube'),
        AppController.noEarnedTime,
      );
      // The same words reach the browser page. It gets no `earned` field, which
      // extensions before 1.6.26 offer to spend on the site.
      c.trackingEnabled = true;
      final blocked = c.websiteRestrictions();
      expect(blocked.containsKey('earned'), isFalse);
      expect(
        (blocked['blocked'] as List).single,
        containsPair('domain', 'youtube.com'),
      );
      expect(c.restrictionForSource('web:unlisted.test'), isNull);
    },
  );

  test('earned minutes open it, and using it counts them down', () async {
    focused(50);
    expect(c.earnedLeft, 10);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await use('web:youtube.com', 8 * 60, 4);
    expect(c.earnedLeft, 6);
    await use('android:com.google.android.youtube', 9 * 60, 6);
    expect(c.earnedLeft, 0);
    // Only 10 of the rule's 60 minutes are used.
    expect(
      c.restrictionForSource('web:youtube.com'),
      AppController.noEarnedTime,
    );
  });

  test('the same minutes on two devices count once', () async {
    focused(50);
    await use('web:youtube.com', 8 * 60, 4, device: 'pc');
    await use('android:com.google.android.youtube', 8 * 60, 4, device: 'phone');
    expect(c.earnedLeft, 6);
  });

  test('earned minutes never open an app past its rule', () async {
    focused(300);
    expect(c.earnedLeft, 60);
    await use('web:youtube.com', 8 * 60, 60);
    expect(c.earnedLeft, 0);
    // More earned time later in the day: the limit still holds.
    focused(300);
    expect(c.earnedLeft, greaterThan(0));
    expect(c.restrictionForSource('web:youtube.com'), 'Daily budget reached');
    expect(c.blockSpan('web:youtube.com')?.label, 'Daily limit reached');
  });

  test('a tracked-only rule stays open with no earned time', () async {
    await c.saveRule(
      ActivityRule(
        id: 'watch',
        name: 'Watch',
        sources: ['web:tracked.test'],
        focusBlock: false,
      ),
    );
    expect(c.earnedLeft, 0);
    expect(c.restrictionForSource('web:tracked.test'), isNull);
    // Its time does not use up earned minutes either.
    focused(50);
    await use('web:tracked.test', 8 * 60, 30);
    expect(c.earnedLeft, 10);
  });

  test('during a focus session every blocking rule app is shut', () async {
    focused(50);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    expect(c.earnedLeft, 10);
    expect(
      c.restrictionForSource('web:youtube.com'),
      'Focus session in progress',
    );
    expect(c.blockedBecause('web:youtube.com'), 'during your focus session');
    expect(c.blockSpan('web:youtube.com')?.until, c.session!.end);
    expect(c.restrictionForSource('web:docs.test'), isNull);
  });

  void allowPasses(int minutes) => c.askAi =
      ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
      }) async {
        expect(because, 'because no earned time is left');
        return (allow: true, message: 'Okay.', minutes: minutes);
      };

  // Source: "if AI pass, then like it shouldnt be like owed in my opinion as
  // if its allowed by AI probably good reason".
  test('time under an AI pass is never taken from earned minutes', () async {
    allowPasses(10);
    // Granted at 10:00 with nothing earned.
    await c.requestPass(
      'web:youtube.com',
      name: 'youtube.com',
      reason: 'Class',
    );
    focused(50);
    await use('web:youtube.com', 8 * 60, 4);
    expect(c.earnedLeft, 6);
    now = DateTime.utc(2026, 11, 10, 10, 20);
    await use('web:m.youtube.com', 9 * 60 + 58, 10, device: c.deviceId);
    // Used from 9:58 to 10:08: only the 2 minutes before the pass count.
    expect(c.earnedLeft, 4);
    // The pass opened nothing on another device, nor another app here.
    await use('web:youtube.com', 10 * 60, 1, device: 'other');
    expect(c.earnedLeft, 3);
    await use(
      'android:com.google.android.youtube',
      10 * 60 + 2,
      1,
      device: c.deviceId,
    );
    expect(c.earnedLeft, 2);
    // After the pass ends at 10:10, the same site counts again.
    await use('web:youtube.com', 10 * 60 + 12, 1, device: c.deviceId);
    expect(c.earnedLeft, 1);
  });

  test(
    'an AI pass opens at 0, owes nothing, and fills the daily limit',
    () async {
      allowPasses(30);
      expect(c.canAskForPass('web:youtube.com'), isTrue);
      await c.requestPass(
        'web:youtube.com',
        name: 'youtube.com',
        reason: 'Class',
      );
      expect(c.restrictionForSource('web:youtube.com'), isNull);
      await use('web:youtube.com', 9 * 60, 30);
      await use('web:youtube.com', 10 * 60, 30, device: c.deviceId);
      now = DateTime.utc(2026, 11, 10, 11);
      // The first focus after it is all spendable: nothing to pay back.
      focused(150);
      expect(c.earnedLeft, 0, reason: 'the 30 unpassed minutes used them');
      focused(5);
      expect(c.earnedLeft, 1);
      // 30 minutes under the pass and 30 outside it reach the 60 minute limit.
      expect(c.restrictionForSource('web:youtube.com'), 'Daily budget reached');
    },
  );

  // Source: "using app more than earned in break shouldnt be possible".
  test('a break opens a rule app only while earned minutes last', () async {
    await c.recordUnlock('take a break', 'Rest', takeBreak: true);
    expect(c.onBreak, isTrue);
    expect(
      c.restrictionForSource('web:youtube.com'),
      AppController.noEarnedTime,
    );
    focused(5);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await use('web:youtube.com', 9 * 60, 1);
    expect(
      c.restrictionForSource('web:youtube.com'),
      AppController.noEarnedTime,
    );
  });

  test('with earned minutes a break still lifts limits, schedules and Lock '
      'hours', () async {
    final allDay = ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5, 6, 7],
      startMinute: 0,
      endMinute: 1439,
    );
    await c.saveRule(
      ActivityRule(
        id: 'feed',
        name: 'Feed',
        sources: ['web:feed.test'],
        focusBlock: false,
        schedules: [allDay],
      ),
    );
    await c.saveRule(
      ActivityRule(
        id: 'chat',
        name: 'Chat',
        sources: ['web:chat.test'],
        focusBlock: true,
      ),
    );
    await c.setFocusHours([allDay]);
    focused(500);
    await use('web:youtube.com', 8 * 60, 60);
    const shut = {
      'web:youtube.com': 'Daily budget reached',
      'web:feed.test': 'Scheduled restriction',
      'web:chat.test': 'Lock hours',
    };
    for (final entry in shut.entries) {
      expect(c.restrictionForSource(entry.key), entry.value);
    }
    await c.recordUnlock('take a break', 'Rest', takeBreak: true);
    for (final source in shut.keys) {
      expect(c.restrictionForSource(source), isNull, reason: source);
    }
  });

  // Source: "there should be like something showing how much earned minutes
  // already".
  test('the balance says what is left and what was earned today', () async {
    focused(83);
    await use('web:youtube.com', 8 * 60, 4);
    final balance = c.earnedBalance!;
    expect(balance.line, '12 min left · 16 earned today');
    expect(balance.title, '12 min of earned time left');
    expect(balance.tooltip, 'Grindset - 12 min of earned time left');
  });

  // Source: the same ask; the approved plan shows 0 with the way to the next
  // minute.
  test('at 0 the balance says how much focus earns the next minute', () async {
    final none = c.earnedBalance!;
    expect(none.line, '0 min · focus 5 more min to earn 1');
    expect(none.title, 'No earned time left');
    expect(none.tooltip, 'Grindset - no earned time left');
    focused(7);
    await use('web:youtube.com', 8 * 60, 1);
    expect(c.earnedBalance!.line, '0 min · focus 3 more min to earn 1');
  });

  // Source: the same ask; the approved plan has it grow during a session.
  test('the balance grows while a focus session runs', () async {
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    expect(c.earnedBalance!.left, 0);
    now = now.add(const Duration(minutes: 10));
    expect(c.earnedBalance!.left, 2);
  });

  // Source: "the earning stuff here its just added here right no like setting
  // for it".
  test('turned off, rule apps follow only their own limits', () async {
    await c.setEarnedTime(enabled: false, focusMinutes: 5);
    expect(c.earnedBalance, isNull);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    // Video does not block while focusing, so nothing shuts it now.
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await use('web:youtube.com', 8 * 60, 60);
    expect(c.restrictionForSource('web:youtube.com'), 'Daily budget reached');
  });

  // Source: "user should be able to pick with custom number they choose".
  test('a custom rate earns one minute per that much focus', () async {
    await c.setEarnedTime(enabled: true, focusMinutes: 10);
    focused(50);
    expect(c.earnedLeft, 5);
    expect(c.earnedBalance!.line, '5 min left · 5 earned today');
    await c.setEarnedTime(enabled: true, focusMinutes: 1);
    expect(c.earnedLeft, 50);
    expect(
      () => c.setEarnedTime(enabled: true, focusMinutes: 0),
      throwsArgumentError,
    );
    expect(
      () => c.setEarnedTime(enabled: true, focusMinutes: 121),
      throwsArgumentError,
    );
  });

  test('the setting survives a restart', () async {
    await c.setEarnedTime(enabled: false, focusMinutes: 12);
    final again = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(again.dispose);
    await again.initialize(poll: false);
    expect(again.earnedTimeEnabled, isFalse);
    expect(again.focusPerEarnedMinute, 12);
  });

  test('strict mode allows earning slower but not turning it off', () async {
    await c.setStrictMode(true);
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    await c.setEarnedTime(enabled: true, focusMinutes: 10);
    expect(c.focusPerEarnedMinute, 10);
    await expectLater(
      c.setEarnedTime(enabled: true, focusMinutes: 5),
      throwsA(isA<StrictModeLocked>()),
    );
    await expectLater(
      c.setEarnedTime(enabled: false, focusMinutes: 10),
      throwsA(isA<StrictModeLocked>()),
    );
    expect(c.earnedTimeEnabled, isTrue);
    expect(c.focusPerEarnedMinute, 10);
  });

  test('overlapping focus sessions across devices are not double-counted', () {
    c.history = [
      FocusSession(
        id: 'pc-focus',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 2, 0),
        end: DateTime.utc(2026, 11, 10, 2, 25),
      ),
      FocusSession(
        id: 'phone-focus',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 2, 10),
        end: DateTime.utc(2026, 11, 10, 2, 35),
      ),
    ];
    // 2:00-2:35 is 35 unique minutes -> 7 earned minutes (not 50 min -> 10).
    expect(c.focusedToday, const Duration(minutes: 35));
    expect(c.earnedToday, 7);
    expect(c.earnedLeft, 7);
  });

  test('in deficit, nextIn reports total focus needed for a usable minute', () async {
    focused(7);
    await use('web:youtube.com', 8 * 60, 2);
    // 7 min focused (1 earned), 2 min used -> need (2 + 1) * 5 - 7 = 8 more min.
    expect(c.earnedLeft, 0);
    expect(c.earnedBalance!.nextIn, 8);
    expect(c.earnedBalance!.line, '0 min · focus 8 more min to earn 1');
  });

  // Source: turning earned time on showed "focus 189 more min to earn 1" for
  // app use from before it was on.
  test(
    'app use from before earned time was turned on does not count',
    () async {
      await c.setEarnedTime(enabled: false, focusMinutes: 5);
      await use('web:youtube.com', 8 * 60, 30);
      await c.setEarnedTime(enabled: true, focusMinutes: 5);
      expect(c.earnedTimeEnabledAt, now);
      expect(c.earnedLeft, 0);
      expect(c.earnedBalance!.line, '0 min · focus 5 more min to earn 1');
      // Focus from earlier in the day still earns.
      focused(50);
      expect(c.earnedLeft, 10);
      expect(c.restrictionForSource('web:youtube.com'), isNull);
      now = DateTime.utc(2026, 11, 10, 10, 20);
      // Only the 2 minutes after 10:00 count.
      await use('web:youtube.com', 9 * 60 + 58, 4, device: 'phone');
      expect(c.earnedLeft, 8);
      await use('web:youtube.com', 10 * 60 + 5, 8);
      expect(c.earnedLeft, 0);
      expect(c.earnedBalance!.nextIn, 5);
      expect(
        c.restrictionForSource('web:youtube.com'),
        AppController.noEarnedTime,
      );
      // The rule's own daily limit still counts the whole day.
      focused(500);
      await use('web:youtube.com', 10 * 60 + 13, 7);
      expect(c.earnedLeft, greaterThan(0));
      expect(c.restrictionForSource('web:youtube.com'), isNull);
      now = DateTime.utc(2026, 11, 10, 10, 40);
      await use('web:youtube.com', 10 * 60 + 20, 11);
      expect(c.earnedLeft, greaterThan(0));
      expect(c.restrictionForSource('web:youtube.com'), 'Daily budget reached');
    },
  );

  test('turned on yesterday, all of today counts', () async {
    await c.setEarnedTime(enabled: false, focusMinutes: 5);
    now = DateTime.utc(2026, 11, 9, 22);
    await c.setEarnedTime(enabled: true, focusMinutes: 5);
    now = DateTime.utc(2026, 11, 10, 10);
    focused(50);
    await use('web:youtube.com', 60, 4);
    expect(c.earnedLeft, 6);
  });

  test('with no start saved, all of today counts', () async {
    await store.saveSetting(
      'earned_time',
      '{"enabled":true,"focus_minutes":5}',
    );
    await c.reloadSharedState();
    expect(c.earnedTimeEnabled, isTrue);
    expect(c.earnedTimeEnabledAt, isNull);
    focused(50);
    await use('web:youtube.com', 60, 4);
    expect(c.earnedLeft, 6);
  });

  test('turning on sets the start, a rate change keeps it, turning off '
      'clears it, and it survives a restart', () async {
    expect(c.earnedTimeEnabledAt, isNull);
    await c.setEarnedTime(enabled: true, focusMinutes: 10);
    expect(c.earnedTimeEnabledAt, isNull, reason: 'it was already on');
    await c.setEarnedTime(enabled: false, focusMinutes: 10);
    expect(c.earnedTimeEnabledAt, isNull);
    await c.setEarnedTime(enabled: true, focusMinutes: 10);
    final on = now;
    expect(c.earnedTimeEnabledAt, on);
    now = now.add(const Duration(minutes: 30));
    await c.setEarnedTime(enabled: true, focusMinutes: 20);
    expect(c.earnedTimeEnabledAt, on);
    final again = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(again.dispose);
    await again.initialize(poll: false);
    expect(again.earnedTimeEnabledAt, on);
    expect(again.focusPerEarnedMinute, 20);
    await c.setEarnedTime(enabled: false, focusMinutes: 20);
    expect(c.earnedTimeEnabledAt, isNull);
    expect(
      decodeEarnedTime(await store.setting('earned_time')).enabledAt,
      isNull,
    );
  });

  test('a start from another device counts use only after it', () async {
    await store.saveSetting(
      'earned_time',
      '{"enabled":true,"focus_minutes":5,"enabled_at":"2026-11-10T09:00:00.000Z"}',
    );
    await c.reloadSharedState();
    expect(c.earnedTimeEnabledAt, DateTime.utc(2026, 11, 10, 9));
    focused(50);
    await use('web:youtube.com', 8 * 60, 4);
    expect(c.earnedLeft, 10);
    await use('web:youtube.com', 9 * 60, 4, device: 'phone');
    expect(c.earnedLeft, 6);
  });

  test('the saved setting reads old and new formats', () {
    expect(decodeEarnedTime('{"enabled":false,"focus_minutes":7}'), (
      enabled: false,
      focusMinutes: 7,
      enabledAt: null,
    ));
    expect(
      decodeEarnedTime(
        '{"enabled":true,"focus_minutes":7,"enabled_at":"2026-11-10T09:00:00+02:00"}',
      ),
      (
        enabled: true,
        focusMinutes: 7,
        enabledAt: DateTime.utc(2026, 11, 10, 7),
      ),
    );
    expect(
      decodeEarnedTime(
        '{"enabled":true,"focus_minutes":7,"enabled_at":"soon"}',
      ),
      (enabled: true, focusMinutes: 7, enabledAt: null),
    );
    expect(
      decodeEarnedTime('{"enabled":true,"focus_minutes":0}'),
      defaultEarnedTime,
    );
    expect(decodeEarnedTime(null), defaultEarnedTime);
    expect(defaultEarnedTime.enabledAt, isNull);
    expect(
      encodeEarnedTime((enabled: true, focusMinutes: 5, enabledAt: null)),
      '{"enabled":true,"focus_minutes":5}',
    );
    final at = DateTime.utc(2026, 11, 10, 9);
    expect(
      decodeEarnedTime(
        encodeEarnedTime((enabled: true, focusMinutes: 5, enabledAt: at)),
      ).enabledAt,
      at,
    );
  });
}
