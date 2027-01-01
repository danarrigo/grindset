import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/block_warning.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _Alerts extends CompletionAlerts {
  _Alerts({super.android = false});
  final warnings = <(String, String)>[];
  @override
  Future<bool> showBlockWarning(String title, String body) async {
    warnings.add((title, body));
    return true;
  }

  @override
  Future<String?> synchronize({
    required bool enabled,
    FocusSession? session,
    bool paused = false,
    String? focused,
    bool offerBreak = true,
  }) async => null;
}

class _Windows extends NativeTracker {
  String? source = _player;
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  Future<bool> setWindowsStudyHotkey(bool enabled) async => false;
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => const {};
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

const _player = 'windows:player.exe';
const _game = 'windows:game.exe';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  group('the time left', () {
    // 8:58:30 on a Wednesday.
    final now = DateTime.utc(2026, 12, 16, 8, 58, 30);
    final nine = DateTime.utc(2026, 12, 16, 9);
    final daily = ActivityRule(
      id: 'video',
      name: 'Video',
      sources: ['web:youtube.com'],
      dailyMinutes: 30,
    );
    final lockHours = [
      ScheduleWindow(
        weekdays: const [1, 2, 3, 4, 5, 6, 7],
        startMinute: 9 * 60,
        endMinute: 10 * 60,
      ),
    ];
    UpcomingBlock? next({
      List<ActivityRule>? rules,
      Duration used = Duration.zero,
      Duration? earnedLeft,
      List<ScheduleWindow> lock = const [],
      List<LockEvent> events = const [],
      List<ScheduleSkip> skips = const [],
      DateTime? passUntil,
      DateTime? breakUntil,
      DateTime? focusUntil,
      bool studying = false,
    }) => upcomingBlock(
      now: now,
      location: tz.UTC,
      rules: rules ?? [daily],
      used: (_) => used,
      lockHours: LockSchedule(schedules: lock, events: events, skips: skips),
      earnedLeft: earnedLeft,
      passUntil: passUntil,
      breakUntil: breakUntil,
      focusUntil: focusUntil,
      studying: studying,
    );

    test('earned minutes running out, in minutes rounded up', () {
      final block = next(earnedLeft: const Duration(seconds: 90))!;
      expect(block.cause, BlockCause.earned);
      expect(block.at, now.add(const Duration(seconds: 90)));
      expect(block.title('YouTube', now), 'YouTube closes in 2 min');
      expect(block.body(tz.UTC), 'Your earned time is almost gone.');
      expect(
        next(earnedLeft: const Duration(seconds: 59))!.minutesLeft(now),
        1,
      );
      expect(
        next(earnedLeft: const Duration(seconds: 61))!.minutesLeft(now),
        2,
      );
      expect(next(earnedLeft: const Duration(minutes: 2))!.minutesLeft(now), 2);
      expect(next(earnedLeft: const Duration(seconds: 121)), isNull);
    });

    test('a daily limit almost reached', () {
      final block = next(used: const Duration(minutes: 28, seconds: 30))!;
      expect(block.cause, BlockCause.dailyLimit);
      expect(block.ruleId, 'video');
      expect(block.body(tz.UTC), 'Its daily limit is almost reached.');
      expect(next(used: const Duration(minutes: 27)), isNull);
    });

    test('one-off blocks warn, and skipped dates do not', () {
      final once = LockEvent(
        date: '2026-12-16',
        startMinute: 9 * 60,
        endMinute: 10 * 60,
      );
      final skip = ScheduleSkip(
        date: '2026-12-16',
        startMinute: 9 * 60,
        endMinute: 10 * 60,
      );
      expect(next(events: [once])!.cause, BlockCause.lockHours);
      expect(next(events: [once])!.at, nine);
      expect(next(lock: lockHours, skips: [skip]), isNull);
      expect(
        next(lock: lockHours, skips: [skip], events: [once])!.cause,
        BlockCause.lockHours,
      );
      // A pass ends while the one-off block is on.
      final pass = now.add(const Duration(minutes: 2));
      expect(next(events: [once], passUntil: pass)!.cause, BlockCause.pass);
      expect(next(lock: lockHours, skips: [skip], passUntil: pass), isNull);
    });

    test('Lock hours and set times start on the minute', () {
      final locked = next(lock: lockHours)!;
      expect(locked.cause, BlockCause.lockHours);
      expect(locked.at, nine);
      expect(locked.body(tz.UTC), 'Lock hours start at 9:00 AM.');
      final scheduled = ActivityRule(
        id: 'evening',
        name: 'Evening',
        sources: ['web:youtube.com'],
        focusBlock: false,
        schedules: lockHours,
      );
      final set = next(rules: [scheduled])!;
      expect(set.cause, BlockCause.schedule);
      expect(set.body(tz.UTC), 'Its blocked time starts at 9:00 AM.');
      expect(
        set.body(tz.getLocation('Asia/Jakarta')),
        'Its blocked time starts at 4:00 PM.',
      );
    });

    test('the earliest cause wins', () {
      expect(
        next(earnedLeft: const Duration(seconds: 100), lock: lockHours)!.cause,
        BlockCause.lockHours,
      );
      expect(
        next(earnedLeft: const Duration(seconds: 80), lock: lockHours)!.cause,
        BlockCause.earned,
      );
      expect(
        next(
          used: const Duration(minutes: 29, seconds: 40),
          earnedLeft: const Duration(seconds: 80),
        )!.cause,
        BlockCause.dailyLimit,
      );
    });

    test('a rule that only tracks, or one a focus profile leaves out, is '
        'not blocked by Lock hours', () {
      final tracked = ActivityRule(
        id: 'tracked',
        name: 'Tracked',
        sources: ['web:youtube.com'],
        focusBlock: false,
      );
      expect(next(rules: [tracked], lock: lockHours), isNull);
      final leftOut = ActivityRule(
        id: 'left-out',
        name: 'Left out',
        sources: ['web:youtube.com'],
        focusBlock: false,
        dailyMinutes: 60,
      );
      expect(next(rules: [leftOut], lock: lockHours), isNull);
    });

    test('until an AI pass ends, only its end matters, and only when the '
        'app would be blocked then', () {
      final soon = now.add(const Duration(seconds: 50));
      // Earned minutes and the limit are low, but the pass opens the app.
      expect(
        next(
          passUntil: now.add(const Duration(minutes: 5)),
          earnedLeft: const Duration(seconds: 10),
          used: const Duration(minutes: 29, seconds: 50),
        ),
        isNull,
      );
      expect(next(passUntil: soon), isNull);
      final gone = next(passUntil: soon, earnedLeft: Duration.zero)!;
      expect(gone.cause, BlockCause.pass);
      expect(gone.at, soon);
      expect(gone.body(tz.UTC), 'The time the AI gave is almost up.');
      // The limit's time runs on under a pass.
      expect(
        next(
          passUntil: soon,
          used: const Duration(minutes: 29, seconds: 20),
        )?.cause,
        BlockCause.pass,
      );
      expect(
        next(passUntil: soon, used: const Duration(minutes: 29))?.cause,
        isNull,
      );
      expect(
        next(
          passUntil: nine.add(const Duration(seconds: 1)),
          lock: lockHours,
        )?.cause,
        BlockCause.pass,
      );
      expect(
        next(
          passUntil: soon,
          focusUntil: now.add(const Duration(hours: 1)),
        )?.cause,
        BlockCause.pass,
      );
    });

    test('a running study period stops earned minutes and the daily limit, '
        'but not Lock hours', () {
      expect(
        next(
          studying: true,
          earnedLeft: const Duration(seconds: 30),
          used: const Duration(minutes: 29, seconds: 50),
        ),
        isNull,
      );
      expect(
        next(
          studying: true,
          earnedLeft: const Duration(seconds: 30),
          lock: lockHours,
        )?.cause,
        BlockCause.lockHours,
      );
    });

    test('a break holds limits, set times and Lock hours, not earned '
        'minutes, and its end counts when something would block then', () {
      final breakEnd = now.add(const Duration(minutes: 1));
      expect(
        next(
          breakUntil: breakEnd.add(const Duration(minutes: 5)),
          lock: lockHours,
        ),
        isNull,
      );
      expect(
        next(
          breakUntil: breakEnd.add(const Duration(minutes: 5)),
          earnedLeft: const Duration(seconds: 30),
        )?.cause,
        BlockCause.earned,
      );
      expect(next(breakUntil: breakEnd), isNull);
      final over = next(
        breakUntil: breakEnd,
        used: const Duration(minutes: 31),
      )!;
      expect(over.cause, BlockCause.breakEnd);
      expect(over.at, breakEnd);
      expect(over.body(tz.UTC), 'Your break ends at 8:59 AM.');
      // A window already open when the break ends.
      final inside = next(
        breakUntil: nine.add(const Duration(seconds: 30)),
        lock: lockHours,
      )!;
      expect(inside.cause, BlockCause.breakEnd);
      // A focus session still running when the break ends.
      expect(
        next(
          breakUntil: breakEnd,
          focusUntil: nine.add(const Duration(minutes: 20)),
        )?.cause,
        BlockCause.breakEnd,
      );
    });

    test('a daily limit is new at midnight', () {
      final late = DateTime.utc(2026, 12, 16, 23, 59);
      expect(
        upcomingBlock(
          now: late,
          location: tz.UTC,
          rules: [daily],
          used: (_) => const Duration(minutes: 28, seconds: 30),
        ),
        isNull,
      );
      expect(
        upcomingBlock(
          now: late,
          location: tz.UTC,
          rules: [daily],
          used: (_) => const Duration(minutes: 29, seconds: 30),
        )?.cause,
        BlockCause.dailyLimit,
      );
    });

    test('earned minutes start over at midnight, also under a break, a study '
        'period or a pass', () {
      final late = DateTime.utc(2026, 12, 16, 23, 58, 30);
      final midnight = DateTime.utc(2026, 12, 17);
      UpcomingBlock? atNight({
        Duration? earnedLeft = const Duration(minutes: 30),
        DateTime? from,
        DateTime? passUntil,
        DateTime? breakUntil,
        bool studying = false,
      }) => upcomingBlock(
        now: from ?? late,
        location: tz.UTC,
        rules: [daily],
        used: (_) => Duration.zero,
        earnedLeft: earnedLeft,
        passUntil: passUntil,
        breakUntil: breakUntil,
        studying: studying,
      );
      final block = atNight()!;
      expect(block.cause, BlockCause.newDay);
      expect(block.at, midnight);
      expect(block.title('YouTube', late), 'YouTube closes in 2 min');
      expect(block.body(tz.UTC), 'Earned time starts over at midnight.');
      expect(atNight(studying: true)?.cause, BlockCause.newDay);
      expect(
        atNight(breakUntil: late.add(const Duration(minutes: 10)))?.cause,
        BlockCause.newDay,
      );
      expect(
        atNight(earnedLeft: const Duration(seconds: 20))?.cause,
        BlockCause.earned,
      );
      final passEnd = midnight.add(const Duration(seconds: 10));
      final pass = atNight(passUntil: passEnd)!;
      expect((pass.cause, pass.at), (BlockCause.pass, passEnd));

      expect(atNight(earnedLeft: null), isNull);
      expect(atNight(from: late.subtract(const Duration(minutes: 1))), isNull);
      expect(atNight(from: midnight), isNull);
    });
  });

  group('on Windows', () {
    late LocalStore store;
    late AppController controller;
    late _Alerts alerts;
    late _Windows tracker;
    late DateTime now;
    late String? host;
    final start = DateTime.utc(2026, 12, 16, 8, 50);

    setUp(() async {
      now = start;
      host = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method != 'activityState') return null;
            return {
              'current': true,
              'idleMs': 0,
              'idleKnown': true,
              'mediaAvailable': true,
              'mediaPlaying': false,
              'host': ?host,
            };
          });
      store = LocalStore.memory();
      await store.saveSetting('tracking_enabled', 'true');
      alerts = _Alerts();
      tracker = _Windows();
      controller = AppController(
        store: store,
        tracker: tracker,
        completionAlerts: alerts,
        clock: () => now,
      );
      await controller.initialize(poll: false);
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, null);
    });

    // Gaps over 5 seconds keep the tracker's own records out of the sums.
    Future<void> at(Duration after, [String? source]) async {
      await pumpEventQueue();
      now = start.add(after);
      if (source != null) tracker.source = source;
      await controller.refresh();
      await pumpEventQueue();
    }

    Future<void> used(String source, Duration length) async {
      await store.putUsage(
        UsageInterval(
          id: 'phone-$source',
          deviceId: 'phone',
          source: source,
          start: DateTime.utc(2026, 12, 16, 7),
          end: DateTime.utc(2026, 12, 16, 7).add(length),
        ),
      );
      await controller.reloadUsage();
    }

    FocusSession focus(String id, int minutes, {int hour = 6}) => FocusSession(
      id: id,
      phase: SessionPhase.focus,
      start: DateTime.utc(2026, 12, 16, hour),
      end: DateTime.utc(2026, 12, 16, hour).add(Duration(minutes: minutes)),
    );

    // Added the day before, so all of today counts.
    Future<void> rules() async {
      now = start.subtract(const Duration(days: 1));
      await controller.saveRule(
        ActivityRule(
          id: 'player',
          name: 'Player',
          sources: [_player],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      await controller.saveRule(
        ActivityRule(
          id: 'games',
          name: 'Games',
          sources: [_game],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      now = start;
    }

    test('earned minutes: once per approach, also across apps that share '
        'them, and again after more focus', () async {
      await rules();
      // 15 focused minutes earn 3.
      controller.history = [focus('a', 15)];
      await at(Duration.zero);
      expect(alerts.warnings, isEmpty);
      await used(_player, const Duration(seconds: 50));
      await at(const Duration(seconds: 10));
      expect(alerts.warnings, isEmpty);
      await used(_player, const Duration(seconds: 70));
      await at(const Duration(seconds: 20));
      expect(alerts.warnings, [
        (
          '${sourceName(_player)} closes in 2 min',
          'Your earned time is almost gone.',
        ),
      ]);
      for (var s = 30; s < 90; s += 10) {
        await at(Duration(seconds: s));
      }
      await at(const Duration(seconds: 100), _game);
      await used(_player, const Duration(seconds: 100));
      await at(const Duration(seconds: 110));
      expect(alerts.warnings, hasLength(1));
      // 10 more focused minutes earn 2 more: 3:20 left.
      controller.history = [focus('a', 15), focus('b', 10, hour: 5)];
      await at(const Duration(seconds: 120));
      expect(alerts.warnings, hasLength(1));
      await used(_player, const Duration(minutes: 3, seconds: 30));
      await at(const Duration(seconds: 130));
      expect(alerts.warnings, hasLength(2));
      expect(alerts.warnings.last.$1, '${sourceName(_game)} closes in 2 min');
    });

    test('an app opened with under 2 minutes left warns then, once', () async {
      await rules();
      controller.history = [focus('a', 5)];
      await used(_player, const Duration(seconds: 15));
      await at(Duration.zero, 'windows:notes.exe');
      await at(const Duration(seconds: 10));
      expect(alerts.warnings, isEmpty);
      await at(const Duration(seconds: 20), _player);
      expect(alerts.warnings, [
        (
          '${sourceName(_player)} closes in 1 min',
          'Your earned time is almost gone.',
        ),
      ]);
      await at(const Duration(seconds: 30), 'windows:notes.exe');
      await at(const Duration(seconds: 40), _player);
      expect(alerts.warnings, hasLength(1));
    });

    test('nothing for a blocked app, Grindset itself, with tracking off or '
        'the setting off', () async {
      await rules();
      controller.history = [focus('a', 5)];
      await used(_player, const Duration(seconds: 30));
      await controller.setBlockWarningsEnabled(false);
      await at(Duration.zero);
      expect(alerts.warnings, isEmpty);
      expect(await store.setting('block_warnings_enabled'), 'false');
      await controller.setBlockWarningsEnabled(true);
      await at(const Duration(seconds: 10), 'windows:grindset.exe');
      expect(alerts.warnings, isEmpty);
      controller.trackingEnabled = false;
      await at(const Duration(seconds: 20), _player);
      expect(alerts.warnings, isEmpty);
      controller.trackingEnabled = true;
      await used(_player, const Duration(minutes: 2));
      await at(const Duration(seconds: 30));
      expect(controller.restrictionForSource(_player), isNotNull);
      expect(alerts.warnings, isEmpty);
    });

    test('a focus session starting is not warned about', () async {
      await controller.saveRule(
        ActivityRule(id: 'player', name: 'Player', sources: [_player]),
      );
      controller.history = [focus('a', 60)];
      await at(Duration.zero);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await at(const Duration(seconds: 10));
      expect(controller.restrictionForSource(_player), isNotNull);
      expect(alerts.warnings, isEmpty);
    });

    test('a site read from the address bar', () async {
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          focusBlock: false,
          dailyMinutes: 30,
        ),
      );
      await controller.setEarnedTime(enabled: false, focusMinutes: 5);
      await used('web:youtube.com', const Duration(minutes: 28, seconds: 30));
      host = 'www.youtube.com';
      await at(Duration.zero, 'windows:chrome.exe');
      expect(alerts.warnings, [
        ('YouTube closes in 2 min', 'Its daily limit is almost reached.'),
      ]);
    });

    test('an AI pass ending, once for all programs of the game', () async {
      const client = 'windows:leagueclientux.exe';
      const match = 'windows:league of legends.exe';
      await controller.saveRule(
        ActivityRule(
          id: 'league',
          name: 'League',
          sources: [client, match],
          focusBlock: false,
          dailyMinutes: 120,
        ),
      );
      now = start;
      controller.passes = {client: start.add(const Duration(minutes: 10))};
      await at(const Duration(minutes: 7), match);
      expect(alerts.warnings, isEmpty);
      await at(const Duration(minutes: 8, seconds: 10), match);
      expect(alerts.warnings, [
        (
          'League of Legends closes in 2 min',
          'The time the AI gave is almost up.',
        ),
      ]);
      await at(const Duration(minutes: 8, seconds: 20), client);
      expect(alerts.warnings, hasLength(1));
    });

    group('Lock hours at 9:00', () {
      setUp(() async {
        await controller.saveRule(
          ActivityRule(id: 'player', name: 'Player', sources: [_player]),
        );
        await controller.setEarnedTime(enabled: false, focusMinutes: 5);
        controller.lockSchedule = LockSchedule(
          schedules: [
            ScheduleWindow(
              weekdays: const [1, 2, 3, 4, 5, 6, 7],
              startMinute: 9 * 60,
              endMinute: 10 * 60,
            ),
          ],
        );
      });

      test('warn 2 minutes before', () async {
        await at(const Duration(minutes: 7, seconds: 50));
        expect(alerts.warnings, isEmpty);
        await at(const Duration(minutes: 8));
        expect(alerts.warnings, [
          (
            '${sourceName(_player)} closes in 2 min',
            'Lock hours start at 9:00 AM.',
          ),
        ]);
        await at(const Duration(minutes: 8, seconds: 10), _game);
        await at(const Duration(minutes: 8, seconds: 20), _player);
        expect(alerts.warnings, hasLength(1));
      });

      test('a break holds them, unless strict mode allows none', () async {
        controller.breakUntil = start.add(const Duration(minutes: 20));
        await at(const Duration(minutes: 8, seconds: 30));
        expect(alerts.warnings, isEmpty);
        controller.strictMode = true;
        await at(const Duration(minutes: 8, seconds: 40));
        expect(alerts.warnings.single.$2, 'Lock hours start at 9:00 AM.');
      });

      test('a break ending into them', () async {
        controller.breakUntil = DateTime.utc(2026, 12, 16, 9, 5);
        await at(const Duration(minutes: 14));
        expect(alerts.warnings, [
          (
            '${sourceName(_player)} closes in 1 min',
            'Your break ends at 9:05 AM.',
          ),
        ]);
      });

      test('an AI pass ending in them', () async {
        controller.passes = {_player: DateTime.utc(2026, 12, 16, 9, 30)};
        await at(const Duration(minutes: 37, seconds: 50));
        expect(alerts.warnings, isEmpty);
        await at(const Duration(minutes: 38, seconds: 20));
        expect(alerts.warnings, [
          (
            '${sourceName(_player)} closes in 2 min',
            'The time the AI gave is almost up.',
          ),
        ]);
      });
    });

    test(
      'a running study period in the app holds its earned minutes',
      () async {
        await rules();
        controller.history = [focus('a', 5)];
        await used(_player, const Duration(seconds: 15));
        controller.studying = (
          id: 'running',
          source: _player,
          start: start,
          seen: start,
        );
        await at(const Duration(seconds: 10));
        expect(alerts.warnings, isEmpty);
      },
    );
  });

  group('on Android', () {
    late LocalStore store;
    late AppController controller;
    late _Alerts alerts;
    late DateTime now;
    late List<String> front;
    late bool blocking;

    setUp(() async {
      now = DateTime.utc(2026, 12, 16, 10);
      front = [];
      blocking = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, (call) async {
            switch (call.method) {
              case 'initializeTracking':
              case 'trackingStatus':
              case 'setTrackingEnabled':
                return {
                  'enabled': true,
                  'running': true,
                  'blockingEnabled': blocking,
                  'error': null,
                };
              case 'hasUsageAccess':
                return true;
              case 'appDetails':
                return <String, Object>{};
              case 'foregroundSources':
                return front;
              case 'readUsage':
                return <Object>[];
              default:
                return null;
            }
          });
      store = LocalStore.memory();
      await store.saveSetting('tracking_enabled', 'true');
      alerts = _Alerts(android: true);
      controller = AppController(
        store: store,
        tracker: _Android(),
        completionAlerts: alerts,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['android:com.google.android.youtube'],
          focusBlock: false,
          dailyMinutes: 30,
        ),
      );
      await controller.setEarnedTime(enabled: false, focusMinutes: 5);
      await store.putUsage(
        UsageInterval(
          id: 'pc',
          deviceId: 'pc',
          source: 'android:com.google.android.youtube',
          start: DateTime.utc(2026, 12, 16, 8),
          end: DateTime.utc(2026, 12, 16, 8, 29),
        ),
      );
      await controller.reloadUsage();
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, null);
    });

    test('an app in front with its daily limit near', () async {
      front = ['android:com.example.launcher'];
      await controller.refresh();
      await pumpEventQueue();
      expect(alerts.warnings, isEmpty);
      front = ['android:com.google.android.youtube'];
      await controller.refresh();
      now = now.add(const Duration(seconds: 1));
      await controller.refresh();
      await pumpEventQueue();
      expect(alerts.warnings, [
        ('YouTube closes in 1 min', 'Its daily limit is almost reached.'),
      ]);
    });

    group('with a weekend limit', () {
      // 18 December 2026 is a Friday, the 19th a Saturday.
      Future<void> weekendRule(int weekend) => controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['android:com.google.android.youtube'],
          focusBlock: false,
          dailyMinutes: 30,
          weekendMinutes: weekend,
        ),
      );
      Future<void> used(int minutes) async {
        final start = DateTime.utc(now.year, now.month, now.day, 6);
        await store.putUsage(
          UsageInterval(
            id: 'pc-$minutes',
            deviceId: 'pc',
            source: 'android:com.google.android.youtube',
            start: start,
            end: start.add(Duration(minutes: minutes)),
          ),
        );
        await controller.reloadUsage();
      }

      Future<void> inFront() async {
        await pumpEventQueue();
        front = ['android:com.example.launcher'];
        await controller.refresh();
        now = now.add(const Duration(seconds: 1));
        front = ['android:com.google.android.youtube'];
        await controller.refresh();
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
        await pumpEventQueue();
      }

      test('on a weekday the weekday limit warns', () async {
        now = DateTime.utc(2026, 12, 18, 10);
        await weekendRule(120);
        await used(29);
        await inFront();
        expect(alerts.warnings, [
          ('YouTube closes in 1 min', 'Its daily limit is almost reached.'),
        ]);
      });

      test('on a Saturday the weekend limit warns, and again once it is '
          'raised', () async {
        now = DateTime.utc(2026, 12, 19, 10);
        await weekendRule(120);
        await used(29);
        await inFront();
        expect(alerts.warnings, isEmpty);
        await used(119);
        await inFront();
        expect(alerts.warnings, [
          ('YouTube closes in 1 min', 'Its daily limit is almost reached.'),
        ]);
        await weekendRule(150);
        await inFront();
        expect(alerts.warnings, hasLength(1));
        await used(149);
        await inFront();
        expect(alerts.warnings, hasLength(2));
        expect(alerts.warnings.last.$2, 'Its daily limit is almost reached.');
      });
    });

    // Source: just after midnight, yesterday's nearly used limit still warned
    // until usage was read again.
    test('a new day starts with the whole limit, before usage is read '
        'again', () async {
      const youtube = 'android:com.google.android.youtube';
      now = DateTime.utc(2026, 12, 16, 23, 57);
      expect(
        controller.upcomingBlockFor(youtube)?.cause,
        BlockCause.dailyLimit,
      );
      now = DateTime.utc(2026, 12, 17, 0, 0, 1);
      expect(controller.upcomingBlockFor(youtube), isNull);
    });

    test('nothing while Android blocking is off', () async {
      blocking = false;
      front = ['android:com.google.android.youtube'];
      await controller.refresh();
      await pumpEventQueue();
      expect(alerts.warnings, isEmpty);
    });
  });
}
