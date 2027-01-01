// Source: "an app in any rule basically needs to be earned to be able to
// used ... even if rule is 1 hr and i still have 1 hr left i cant use".
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/earned_balance.dart';
import 'package:grindset/core/focus_profile.dart';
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
    now = DateTime.utc(2026, 11, 9, 10);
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
    // Added the day before, so all of today counts.
    now = DateTime.utc(2026, 11, 10, 10);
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

  test('during a focus session every app of a rule that blocks while focusing '
      'is shut', () async {
    focused(50);
    await c.startSession(const Duration(minutes: 1), SessionPhase.focus);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    now = now.add(const Duration(minutes: 1));
    final video = c.rules.firstWhere((r) => r.id == 'video');
    await c.saveRule(
      ActivityRule.fromJson({...video.toJson(), 'focus_block': true}),
    );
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
        required source,
        required forPass,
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

  group('an AI pass for a Windows program', () {
    const client = 'windows:leagueclientux.exe';
    const match = 'windows:league of legends.exe';
    const launcher = 'windows:minecraftlauncher.exe';
    const minecraft = 'windows:minecraft.exe';
    const bedrock = 'windows:minecraft.windows.exe';

    // Added the day before, so all of today counts.
    Future<void> games(List<String> sources) async {
      now = DateTime.utc(2026, 11, 9, 10);
      await c.saveRule(
        ActivityRule(
          id: 'games',
          name: 'Games',
          sources: sources,
          focusBlock: false,
          dailyMinutes: 60,
        ),
      );
      now = DateTime.utc(2026, 11, 10, 10);
    }

    for (final (asked, others) in [
      (client, [match, 'windows:leagueclient.exe']),
      (match, [client]),
      ('windows:LeagueClientUx.exe', [match, 'windows:League of Legends.exe']),
      (launcher, [minecraft, bedrock]),
      (minecraft, [launcher, bedrock]),
    ]) {
      test('$asked opens the service\'s others until it ends', () async {
        await games([asked, ...others]);
        allowPasses(10);
        await c.requestPass(asked, name: 'Game', reason: 'Friends');
        for (final source in [asked, ...others]) {
          expect(c.restrictionForSource(source), isNull, reason: source);
          expect(c.passUntil(source), DateTime.utc(2026, 11, 10, 10, 10));
        }
        expect((await store.aiPasses()).single.source, asked);
        now = DateTime.utc(2026, 11, 10, 10, 10);
        for (final source in [asked, ...others]) {
          expect(
            c.restrictionForSource(source),
            AppController.noEarnedTime,
            reason: source,
          );
        }
      });
    }

    test('leaves their time out of earned minutes, not of daily limits, on '
        'the device that asked', () async {
      await games([client, match]);
      allowPasses(10);
      await c.requestPass(client, name: 'League of Legends', reason: 'Cup');
      now = DateTime.utc(2026, 11, 10, 10, 30);
      focused(50);
      await use(match, 10 * 60 + 2, 12, device: c.deviceId);
      expect(c.earnedLeft, 6, reason: 'only 4 minutes were after the pass');
      expect(
        c.ruleUsage(c.rules.singleWhere((r) => r.id == 'games')),
        const Duration(minutes: 12),
      );
      await use(match, 10 * 60 + 2, 3, device: 'other');
      expect(c.earnedLeft, 3);
    });

    test('opens no website, Android app or other program', () async {
      const others = [
        'web:leagueoflegends.com',
        'web:minecraft.net',
        'android:com.mojang.minecraftpe',
        'windows:riot client.exe',
        'windows:mygame.exe',
        'windows:mygamelauncher.exe',
      ];
      await games([client, match, minecraft, ...others]);
      allowPasses(10);
      for (final asked in [client, minecraft, 'windows:mygame.exe']) {
        await c.requestPass(asked, name: 'Game', reason: 'Friends');
      }
      for (final source in others.where((s) => s != 'windows:mygame.exe')) {
        expect(
          c.restrictionForSource(source),
          AppController.noEarnedTime,
          reason: source,
        );
      }
    });

    test('is not opened by a pass for the website', () async {
      await games([client, match, 'web:leagueoflegends.com']);
      allowPasses(10);
      await c.requestPass(
        'web:leagueoflegends.com',
        name: 'League of Legends',
        reason: 'News',
      );
      expect(c.restrictionForSource('web:leagueoflegends.com'), isNull);
      expect(c.restrictionForSource(client), AppController.noEarnedTime);
      expect(c.restrictionForSource(match), AppController.noEarnedTime);
    });

    test('a study period still covers only its own program', () async {
      await games([client, match]);
      focused(50);
      await store.putStudyPeriods([
        StudyPeriod(
          id: 'study',
          deviceId: c.deviceId,
          source: client,
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 9),
        ),
      ], now: now);
      c.studyPeriods = await store.studyPeriods();
      await use(client, 8 * 60, 5, device: c.deviceId);
      expect(c.earnedLeft, 10);
      await use(match, 8 * 60 + 10, 5, device: c.deviceId);
      expect(c.earnedLeft, 5);
    });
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
      now = DateTime.utc(2026, 11, 9, 22);
      await c.setEarnedTime(enabled: false, focusMinutes: 5);
      now = DateTime.utc(2026, 11, 10, 10);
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
    now = now.add(const Duration(days: 1));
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

  // Source: turning earned time off and on again gave back the minutes spent
  // today: 20 earned, 19 used, off, on, 20 left.
  group('turned off and on again:', () {
    void at(int hour, [int minute = 0]) =>
        now = DateTime.utc(2026, 11, 10, hour, minute);
    Future<void> turn(bool on, {int rate = 5}) =>
        c.setEarnedTime(enabled: on, focusMinutes: rate);
    Future<void> restart() async {
      final history = c.history;
      c.dispose();
      c = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      await c.initialize(poll: false);
      c.history = history;
    }

    // 20 earned minutes, 19 of them used.
    setUp(() async {
      focused(100);
      await use('web:youtube.com', 8 * 60, 19);
      expect(c.earnedLeft, 1);
    });

    test('gives nothing back, twice, in strict mode', () async {
      await c.setStrictMode(true);
      for (final minute in [5, 10]) {
        at(10, minute);
        await turn(false);
        at(10, minute + 2);
        await turn(true);
        expect(c.earnedTimeEnabledAt, isNull, reason: 'the whole day counted');
        expect(c.earnedLeft, 1);
      }
    });

    test('keeps the moment it was first turned on today', () async {
      now = DateTime.utc(2026, 11, 9, 22);
      await turn(false);
      at(10);
      await turn(true);
      final start = now;
      at(10, 30);
      await use('web:youtube.com', 10 * 60, 19);
      expect(c.earnedLeft, 1);
      for (final hour in [11, 12]) {
        at(hour);
        await turn(false);
        // Saved again while off, at another rate too.
        await turn(false, rate: 7);
        await turn(false);
        at(hour, 30);
        await turn(true);
        expect(c.earnedTimeEnabledAt, start);
        expect(c.earnedLeft, 1);
      }
    });

    test('counts the time used while it was off', () async {
      await turn(false);
      at(10, 30);
      await use('web:youtube.com', 10 * 60 + 5, 1);
      await turn(true);
      expect(c.earnedLeft, 0);
    });

    test('only until the account day ends, in the account timezone', () async {
      // Midnight in Jakarta is 17:00 UTC.
      await c.setTimezone('Asia/Jakarta');
      at(16, 50);
      await turn(false);
      at(16, 59);
      await turn(true);
      expect(c.earnedTimeEnabledAt, isNull);
      await turn(false);
      at(17);
      await turn(true);
      expect(c.earnedTimeEnabledAt, now);
      // Midnight UTC is no new day there.
      final evening = now;
      at(23, 50);
      await turn(false);
      at(24, 10);
      await turn(true);
      expect(c.earnedTimeEnabledAt, evening);
    });

    test('after a restart, and until the settings are cleared', () async {
      await turn(false);
      await restart();
      expect(c.earnedTimeEnabled, isFalse);
      await turn(true);
      expect(c.earnedLeft, 1);
      await restart();
      expect(c.earnedLeft, 1);
      await turn(false);
      expect(await store.setting('earned_time_off'), isNotNull);
      await store.clearLocalData();
      expect(await store.setting('earned_time_off'), isNull);
    });

    test('a remembered time in the future is now', () async {
      now = DateTime.utc(2026, 11, 13, 10);
      await turn(false);
      now = DateTime.utc(2026, 11, 14, 10);
      await turn(true);
      now = DateTime.utc(2026, 11, 14, 11);
      await turn(false);
      at(10);
      await turn(true);
      expect(c.earnedTimeEnabledAt, now);
      // Turned off tomorrow, by a wrong clock: today.
      now = DateTime.utc(2026, 11, 11, 10);
      await turn(false);
      final start = DateTime.utc(2026, 11, 10, 10);
      at(12);
      await turn(true);
      expect(c.earnedTimeEnabledAt, start);
    });

    for (final broken in [
      'nonsense',
      'null',
      '[]',
      '{}',
      '{"from":null}',
      '{"from":5,"until":"2026-11-10T10:00:00.000Z"}',
      '{"from":"x","until":"2026-11-10T10:00:00.000Z"}',
      '{"from":null,"until":"soon"}',
    ]) {
      test('unreadable memory breaks nothing: $broken', () async {
        await turn(false);
        await store.saveSetting('earned_time_off', broken);
        await restart();
        await turn(true);
        expect(c.earnedTimeEnabledAt, now);
        await store.saveSetting('earned_time_off', broken);
        await turn(false);
        await turn(true);
        expect(c.earnedTimeEnabledAt, now);
      });
    }
  });

  // Source: "someone with 20 earned minutes left adds a rule for Instagram,
  // which they used for an hour this morning. The 20 minutes are gone at once".
  group('only use from the moment an app was added counts:', () {
    ActivityRule rule(String id, List<String> sources, {int? minutes = 600}) =>
        ActivityRule(
          id: id,
          name: id,
          sources: sources,
          focusBlock: false,
          dailyMinutes: minutes,
        );
    ActivityRule saved(String id) => c.rules.singleWhere((r) => r.id == id);
    void at(int hour, [int minute = 0]) =>
        now = DateTime.utc(2026, 11, 10, hour, minute);
    Future<void> restart() async {
      c.dispose();
      c = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      final history = [
        FocusSession(
          id: 'again',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 11, 10, 1),
          end: DateTime.utc(2026, 11, 10, 3, 30),
        ),
      ];
      await c.initialize(poll: false);
      c.history = history;
    }

    // 30 earned minutes, 10 of them used on YouTube: 20 left.
    setUp(() async {
      focused(150);
      await use('web:youtube.com', 8 * 60, 10);
      expect(c.earnedLeft, 20);
    });

    test('a starter for an app used for an hour takes no minutes', () async {
      await use('android:com.instagram.android', 7 * 60, 60);
      await c.addStarterRule('Instagram', {
        'web:instagram.com',
        'android:com.instagram.android',
      }, null);
      expect(c.earnedLeft, 20);
      expect(c.restrictionForSource('web:youtube.com'), isNull);
      expect(c.restrictionForSource('web:instagram.com'), isNull);
      at(10, 30);
      await use('web:instagram.com', 10 * 60 + 5, 5);
      expect(c.earnedLeft, 15);
    });

    test('its daily limit still counts the whole day', () async {
      await use('web:instagram.com', 7 * 60, 60);
      await c.saveRule(rule('insta', ['web:instagram.com'], minutes: 60));
      expect(c.earnedLeft, 20);
      expect(
        c.restrictionForSource('web:instagram.com'),
        'Daily budget reached',
      );
      expect(c.restrictionForSource('web:youtube.com'), isNull);
    });

    test('a limit set from the browser', () async {
      c.trackingEnabled = true;
      await use('web:game.test', 7 * 60, 60);
      await c.limitSite('game.test', 90);
      expect(c.earnedLeft, 20);
      at(10, 30);
      await use('web:game.test', 10 * 60, 5);
      expect(c.earnedLeft, 15);
      await c.limitSite('game.test', 80, rule: c.rules.last.id);
      expect(c.earnedLeft, 15);
    });

    test('an app added to an existing rule', () async {
      await use('web:instagram.com', 7 * 60, 60);
      await c.saveRule(
        rule('video', [...saved('video').sources, 'web:instagram.com']),
      );
      expect(c.earnedLeft, 20, reason: 'YouTube keeps counting all of today');
      at(10, 30);
      await use('web:instagram.com', 10 * 60, 4);
      expect(c.earnedLeft, 16);
      await use('web:youtube.com', 9 * 60, 6);
      expect(c.earnedLeft, 10);
    });

    test('a rule that only tracked and starts to need minutes', () async {
      await use('web:docs.test', 7 * 60, 60);
      expect(saved('work').countedFrom, isEmpty);
      await c.saveRule(rule('work', ['web:docs.test']));
      expect(c.earnedLeft, 20);
      at(10, 30);
      await use('web:docs.test', 10 * 60, 5);
      expect(c.earnedLeft, 15);
      // Only tracking again, and back: from the same moment.
      await c.saveRule(rule('work', ['web:docs.test'], minutes: null));
      expect(saved('work').countedFrom, isEmpty);
      expect(c.earnedLeft, 20);
      await c.saveRule(rule('work', ['web:docs.test']));
      expect(c.earnedLeft, 15);
    });

    test('of several rules on one app, the earliest', () async {
      await c.saveRule(rule('one', ['web:game.test']));
      at(11);
      await use('web:game.test', 10 * 60 + 30, 5);
      expect(c.earnedLeft, 15);
      await c.saveRule(rule('two', ['web:game.test']));
      expect(c.earnedLeft, 15);
      // A rule that only tracks says nothing about earned minutes.
      await c.saveRule(rule('three', ['web:chat.test'], minutes: null));
      await use('web:chat.test', 7 * 60, 60);
      at(12);
      await c.saveRule(rule('four', ['web:chat.test']));
      expect(c.earnedLeft, 15);
      // A new rule for an app that already counts all day changes nothing.
      await c.saveRule(rule('five', ['web:youtube.com']));
      expect(c.earnedLeft, 15);
    });

    test('a page of a site that was already covered stays covered', () async {
      await use('web:m.youtube.com', 9 * 60, 5);
      expect(c.earnedLeft, 15);
      await c.saveRule(
        rule('video', [...saved('video').sources, 'web:m.youtube.com']),
      );
      expect(c.earnedLeft, 15);
      final moments = saved('video').countedFrom;
      expect(moments['web:m.youtube.com'], moments['web:youtube.com']);
    });

    test('an app removed and added again, from the same moment', () async {
      final moment = now;
      final sources = saved('video').sources;
      await c.saveRule(rule('video', [...sources, 'web:game.test']));
      at(11);
      await use('web:game.test', 10 * 60 + 30, 5);
      expect(c.earnedLeft, 15);
      await c.saveRule(rule('video', [...sources]));
      expect(c.earnedLeft, 20);
      await c.saveRule(rule('video', [...sources, 'web:game.test']));
      expect(c.earnedLeft, 15);
      expect(saved('video').countedFrom['web:game.test'], moment);
      at(11, 30);
      await use('web:game.test', 11 * 60 + 10, 3);
      expect(c.earnedLeft, 12);
    });

    test('a rule deleted and made again gives nothing back, twice, in strict '
        'mode', () async {
      await use('web:youtube.com', 9 * 60, 19);
      final moment = saved('video').countedFrom['web:youtube.com']!;
      await c.setStrictMode(true);
      expect(c.earnedLeft, 1);
      for (final (from, to) in [('video', 'again'), ('again', 'third')]) {
        await c.deleteRule(from);
        expect(c.earnedLeft, 30);
        at(10, to == 'again' ? 5 : 10);
        await c.saveRule(rule(to, ['web:youtube.com']));
        expect(c.earnedLeft, 1);
        expect(saved(to).countedFrom, {'web:youtube.com': moment});
      }
    });

    test('a page of a site that was removed keeps counting, and an app never '
        'in a rule counts from now', () async {
      await use('web:m.youtube.com', 9 * 60, 5);
      await use('web:game.test', 7 * 60, 60);
      expect(c.earnedLeft, 15);
      final moment = saved('video').countedFrom['web:youtube.com'];
      await c.deleteRule('video');
      await c.saveRule(rule('new', ['web:m.youtube.com', 'web:game.test']));
      expect(saved('new').countedFrom, {
        'web:m.youtube.com': moment,
        'web:game.test': now,
      });
      expect(c.earnedLeft, 25, reason: '5 minutes were on the page');
      await c.saveRule(rule('new', ['web:youtube.com', 'web:game.test']));
      expect(c.earnedLeft, 15);
    });

    test('a second rule for the same app, before the first is deleted, gives '
        'nothing back', () async {
      final moment = saved('video').countedFrom['web:youtube.com'];
      await c.saveRule(rule('second', ['web:youtube.com']));
      await c.deleteRule('video');
      expect(c.earnedLeft, 20);
      expect(saved('second').countedFrom, {'web:youtube.com': moment});
    });

    test('only until the account day ends, in the account timezone', () async {
      // Midnight in Jakarta is 17:00 UTC.
      await c.setTimezone('Asia/Jakarta');
      at(16, 50);
      await c.saveRule(rule('game', ['web:game.test']));
      final moment = now;
      at(16, 55);
      await c.deleteRule('game');
      at(16, 59);
      await c.saveRule(rule('game', ['web:game.test']));
      expect(saved('game').countedFrom, {'web:game.test': moment});
      await c.deleteRule('game');
      at(17, 1);
      await c.saveRule(rule('game', ['web:game.test']));
      expect(saved('game').countedFrom, {'web:game.test': now});
      // Midnight UTC is no new day there.
      final evening = now;
      at(23, 50);
      await c.deleteRule('game');
      at(24, 10);
      await c.saveRule(rule('game', ['web:game.test']));
      expect(saved('game').countedFrom, {'web:game.test': evening});
    });

    test('after a restart, and until the settings are cleared', () async {
      await c.deleteRule('video');
      await restart();
      await c.saveRule(rule('video', ['web:youtube.com']));
      expect(c.earnedLeft, 20);
      await c.deleteRule('video');
      expect(await store.setting('stopped_counting'), contains('youtube'));
      await store.clearLocalData();
      expect(await store.setting('stopped_counting'), isNull);
    });

    test('a remembered moment in the future is now, and old ones are '
        'dropped', () async {
      now = DateTime.utc(2026, 11, 13, 10);
      await c.saveRule(rule('game', ['web:game.test']));
      await c.deleteRule('game');
      at(10);
      await c.saveRule(rule('game', ['web:game.test']));
      expect(saved('game').countedFrom, {'web:game.test': now});
      await c.deleteRule('game');
      expect(await store.setting('stopped_counting'), contains('game.test'));
      now = DateTime.utc(2026, 11, 11, 10);
      await c.saveRule(rule('other', ['web:chat.test']));
      expect(await store.setting('stopped_counting'), '{}');
    });

    for (final broken in [
      'nonsense',
      '[]',
      '{"web:game.test":5}',
      '{"web:game.test":{"from":null}}',
      '{"web:game.test":{"from":"x","until":"2026-11-10T10:00:00.000Z"}}',
    ]) {
      test('unreadable memory breaks nothing: $broken', () async {
        await store.saveSetting('stopped_counting', broken);
        await restart();
        await c.saveRule(rule('game', ['web:game.test']));
        expect(saved('game').countedFrom, {'web:game.test': now});
        await store.saveSetting('stopped_counting', broken);
        await c.sharedState.receive({
          'kind': 'rule',
          'id': 'remote',
          'revision': 1,
          'value': {
            'id': 'remote',
            'name': 'Remote',
            'sources': ['web:chat.test'],
            'daily_minutes': 30,
            'schedules': <Object>[],
          },
        });
        await store.saveSetting('stopped_counting', broken);
        await c.deleteRule('game');
        await c.saveRule(rule('game', ['web:game.test']));
        expect(saved('game').countedFrom, {'web:game.test': now});
      });
    }

    test('an app in use across the moment, only after it', () async {
      await use('web:game.test', 9 * 60 + 50, 10);
      await c.saveRule(rule('game', ['web:game.test']));
      expect(c.earnedLeft, 20);
      at(10, 15);
      await use('web:game.test', 9 * 60 + 50, 17);
      await store.putUsage(
        UsageInterval(
          id: 'longer',
          deviceId: 'phone',
          source: 'web:game.test',
          start: DateTime.utc(2026, 11, 10, 9, 50),
          end: DateTime.utc(2026, 11, 10, 10, 8),
        ),
      );
      await c.reloadUsage();
      expect(c.earnedLeft, 12);
    });

    test('after a restart, and all of the next day', () async {
      await use('web:game.test', 7 * 60, 60);
      await c.saveRule(rule('game', ['web:game.test']));
      final moment = now;
      at(10, 30);
      await restart();
      expect(saved('game').countedFrom, {'web:game.test': moment});
      expect(c.earnedLeft, 20);
      now = DateTime.utc(2026, 11, 11, 0, 20);
      final midnight = DateTime.utc(2026, 11, 11);
      await store.putUsage(
        UsageInterval(
          id: 'next-day',
          deviceId: 'pc',
          source: 'web:game.test',
          start: midnight,
          end: midnight.add(const Duration(minutes: 7)),
        ),
      );
      await c.reloadUsage();
      c.history = [
        FocusSession(
          id: 'next-focus',
          phase: SessionPhase.focus,
          start: midnight,
          end: midnight.add(const Duration(minutes: 20)),
        ),
      ];
      expect(c.earnedToday, 4);
      expect(c.earnedBalance!.nextIn, 20);
    });

    test('new names, limits, times and focus profiles keep it, and it is '
        'dropped after two days', () async {
      await c.saveRule(rule('game', ['web:game.test']));
      final moment = {'web:game.test': now};
      at(10, 30);
      await c.saveRule(
        ActivityRule(
          id: 'game',
          name: 'Renamed',
          sources: ['web:game.test'],
          dailyMinutes: 45,
          schedules: [
            ScheduleWindow(weekdays: [6], startMinute: 60, endMinute: 120),
          ],
        ),
      );
      expect(saved('game').countedFrom, moment);
      await c.saveFocusProfile(
        FocusProfile(id: 'p', name: 'P', ruleIds: ['video']),
      );
      await c.applyFocusProfile('p');
      expect(saved('game').countedFrom, moment);
      now = now.add(const Duration(days: 2));
      await c.saveRule(rule('game', ['web:game.test']));
      expect(saved('game').countedFrom, isEmpty);
    });

    test('a moment in the future, once the clock is right, is now', () async {
      now = DateTime.utc(2026, 11, 13, 10);
      await c.saveRule(rule('game', ['web:game.test']));
      at(10);
      await use('web:game.test', 7 * 60, 60);
      expect(c.earnedLeft, 20);
      await c.refresh();
      expect(saved('game').countedFrom, {'web:game.test': now});
      expect(c.earnedLeft, 20);
      at(10, 30);
      await use('web:game.test', 10 * 60 + 5, 5);
      expect(c.earnedLeft, 15);
      await c.refresh();
      expect(c.earnedLeft, 15);
    });
  });
}
