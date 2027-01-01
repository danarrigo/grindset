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
  late LocalStore store;
  late AppController c;
  final noon = DateTime.utc(2026, 11, 16, 12);
  late DateTime at;
  setUp(() async {
    at = noon;
    store = LocalStore.memory();
    c = AppController(store: store, tracker: NativeTracker(), clock: () => at);
    await c.initialize(poll: false);
    await c.saveRule(
      ActivityRule(
        id: 'social',
        name: 'Social',
        sources: ['windows:discord.exe'],
        focusBlock: false,
        dailyMinutes: 47,
      ),
    );
    await c.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        focusBlock: true,
        schedules: [
          ScheduleWindow(weekdays: [1], startMinute: 540, endMinute: 1020),
        ],
      ),
    );
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });
  test('saving a profile does not apply it or start a timer', () async {
    final before = c.rules.map((r) => r.toJson()).toList();
    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
    );
    expect(c.rules.map((r) => r.toJson()).toList(), before);
    expect(c.session, isNull);
    expect(c.selectedFocusProfile, isNull);
    expect((await store.setting('focus_profiles'))!, contains('Work'));
  });
  test('applying changes only local focus flags and preserves budgets, schedules and outbox', () async {
    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
    );
    final before = c.rules.map((r) => r.toJson()).toList();
    final queued = await store
        .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
        .getSingle();
    await c.applyFocusProfile('work');
    expect(c.rules.map((r) => r.toJson()).toList(), [
      {...before[0], 'focus_block': true},
      {...before[1], 'focus_block': false},
    ]);
    expect(c.restrictionForSource('web:youtube.com'), 'Scheduled restriction');
    expect(c.session, isNull);
    expect(c.selectedFocusProfile?.name, 'Work');
    expect(
      (await store
              .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
              .getSingle())
          .read<int>('n'),
      queued.read<int>('n'),
    );
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    expect(c.session!.label, 'Work');
  });
  test('profiles and selection survive restart without overwriting later manual choices', () async {
    await c.saveFocusProfile(
      FocusProfile(id: 'study', name: 'Study', ruleIds: ['social']),
    );
    await c.applyFocusProfile('study');
    c.dispose();
    c = AppController(store: store, tracker: NativeTracker(), clock: () => at);
    await c.initialize(poll: false);
    expect(c.selectedFocusProfile?.name, 'Study');
    final rule = c.rules.first;
    await c.saveRule(
      ActivityRule.fromJson({...rule.toJson(), 'focus_block': false}),
    );
    expect(c.selectedFocusProfile, isNull);
  });
  test('a profile with a deleted activity cannot silently clear blocking selection', () async {
    await c.saveFocusProfile(
      FocusProfile(id: 'sleep', name: 'Sleep', ruleIds: ['social']),
    );
    await c.deleteRule('social');
    final before = c.rules.map((r) => r.toJson()).toList();
    await expectLater(c.applyFocusProfile('sleep'), throwsStateError);
    expect(c.rules.map((r) => r.toJson()).toList(), before);
  });
  test(
    'switching a profile during focus preserves the existing timer deadline',
    () async {
      await c.saveFocusProfile(
        FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
      );
      await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
      final before = c.session!.toJson();
      await c.applyFocusProfile('work');
      expect(c.session!.toJson(), before);
      expect(c.preferredMinutes(SessionPhase.focus), 25);
    },
  );

  test(
    'a profile changes what blocks during focus, not what needs earned time',
    () async {
      await c.saveRule(
        ActivityRule(
          id: 'track',
          name: 'Track',
          sources: ['web:tracked.test'],
          focusBlock: false,
        ),
      );
      await c.saveRule(
        ActivityRule(
          id: 'games',
          name: 'Games',
          sources: ['web:game.test'],
          focusBlock: true,
        ),
      );
      ActivityRule rule(String id) => c.rules.firstWhere((r) => r.id == id);
      expect(rule('track').gatesEarnedTime, isFalse);
      expect(rule('games').gatesEarnedTime, isTrue);

      await c.saveFocusProfile(
        FocusProfile(id: 'track', name: 'Track', ruleIds: ['track']),
      );
      await c.applyFocusProfile('track');
      expect(rule('track').focusBlock, isTrue);
      expect(rule('track').gatesEarnedTime, isFalse);
      expect(rule('games').focusBlock, isFalse);
      expect(rule('games').gatesEarnedTime, isTrue);
      expect(rule('social').gatesEarnedTime, isTrue);
      expect(rule('video').gatesEarnedTime, isTrue);
    },
  );

  // Added the day before, so all of today counts.
  Future<void> addGames() async {
    at = noon.subtract(const Duration(days: 1));
    await c.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    at = noon;
  }

  Future<void> play(AppController on, int minutes) async {
    await on.store.putUsage(
      UsageInterval(
        id: 'played',
        deviceId: 'phone',
        source: 'web:game.test',
        start: at.subtract(const Duration(hours: 2)),
        end: at.subtract(const Duration(hours: 2)).add(
          Duration(minutes: minutes),
        ),
      ),
    );
    await on.reloadUsage();
  }

  final focused = FocusSession(
    id: 'earlier',
    phase: SessionPhase.focus,
    start: noon.subtract(const Duration(minutes: 100)),
    end: noon,
  );

  test('after a profile on one device, both still show the same earned time', () async {
    final otherStore = LocalStore.memory();
    final other = AppController(
      store: otherStore,
      tracker: NativeTracker(),
      clock: () => at,
    );
    addTearDown(() async {
      other.dispose();
      await otherStore.close();
    });
    await other.initialize(poll: false);
    await addGames();
    final here = SharedState(store);
    final there = SharedState(otherStore);
    var revision = 0;
    for (final change in await here.pending()) {
      final record = {
        'kind': change.kind,
        'id': change.id,
        'revision': ++revision,
        'value': change.value,
      };
      await here.accept(change, applied: true, record: record);
      await there.receive(record);
    }
    await other.reloadSharedState();
    for (final device in [c, other]) {
      await play(device, 12);
      device.history = [focused];
      expect(device.earnedLeft, 8);
    }

    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
    );
    await c.applyFocusProfile('work');
    expect(c.earnedLeft, 8);
    expect(other.earnedLeft, 8);
  });

  test('an app a profile leaves out opens during focus, on earned minutes', () async {
    await addGames();
    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
    );
    await c.applyFocusProfile('work');
    c.history = [focused];
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    expect(
      c.restrictionForSource('windows:discord.exe'),
      'Focus session in progress',
    );
    expect(c.earnedLeft, 20);
    expect(c.restrictionForSource('web:game.test'), isNull);

    await play(c, 20);
    expect(c.earnedLeft, 0);
    expect(c.restrictionForSource('web:game.test'), AppController.noEarnedTime);
  });

  test('deleting an applied profile does not unblock its activities', () async {
    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
    );
    await c.applyFocusProfile('work');
    final before = c.rules.map((r) => r.toJson()).toList();
    await c.deleteFocusProfile('work');
    expect(c.rules.map((r) => r.toJson()).toList(), before);
    expect(c.selectedFocusProfile, isNull);
  });
  test(
    'profiles require activities and reject ambiguous duplicate names',
    () async {
      expect(
        () => FocusProfile(id: 'empty', name: 'Work', ruleIds: []),
        throwsArgumentError,
      );
      await c.saveFocusProfile(
        FocusProfile(id: 'a', name: 'Work', ruleIds: ['social']),
      );
      await expectLater(
        c.saveFocusProfile(
          FocusProfile(id: 'b', name: 'work', ruleIds: ['video']),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'rules that arrived without blocking during focus are repaired once',
    () async {
      // As left by earlier versions: the account's rules arrived switched off
      // during focus, never chosen on this device. One is a choice made here.
      final repairStore = LocalStore.memory();
      addTearDown(repairStore.close);
      await repairStore.saveRules([
        ActivityRule(
          id: 'arrived',
          name: 'Social media',
          sources: ['web:reddit.com'],
          focusBlock: false,
          dailyMinutes: 60,
        ),
        ActivityRule(
          id: 'chosen',
          name: 'Games',
          sources: ['web:steampowered.com'],
          focusBlock: false,
        ),
      ]);
      await repairStore.saveSetting(
        'focus_flags',
        '{"chosen":false,"gone":false}',
      );
      final repaired = AppController(
        store: repairStore,
        tracker: NativeTracker(),
        clock: () => at,
      );
      addTearDown(repaired.dispose);
      await repaired.initialize(poll: false);
      bool blocks(String id) =>
          repaired.rules.singleWhere((r) => r.id == id).focusBlock;
      expect(blocks('arrived'), isTrue);
      expect(blocks('chosen'), isFalse);

      // Once: turning it off afterwards sticks across restarts.
      await repaired.saveRule(
        ActivityRule.fromJson({
          ...repaired.rules.singleWhere((r) => r.id == 'arrived').toJson(),
          'focus_block': false,
        }),
      );
      final again = AppController(
        store: repairStore,
        tracker: NativeTracker(),
        clock: () => at,
      );
      addTearDown(again.dispose);
      await again.initialize(poll: false);
      expect(
        again.rules.singleWhere((r) => r.id == 'arrived').focusBlock,
        isFalse,
      );
    },
  );

  group('earned time left over from up to 1.11.0', () {
    late LocalStore old;
    setUp(() => old = LocalStore.memory());
    tearDown(() => old.close());

    ActivityRule games({bool focus = false, bool? earned}) => ActivityRule(
      id: 'games',
      name: 'Games',
      sources: ['web:game.test'],
      focusBlock: focus,
      earnedBlock: earned,
    );

    /// The rule as the account has it, then as this device had it.
    Future<void> left(Map<String, Object?> account, ActivityRule here) async {
      await SharedState(old).receive({
        'kind': 'rule',
        'id': 'games',
        'revision': 1,
        'value': {
          ...games().toJson()..remove('focus_block'),
          ...account,
        },
      });
      await old.saveRules([here]);
      await old.saveSetting('focus_flags', '{"games":${here.focusBlock}}');
    }

    Future<ActivityRule> start() async {
      final updated = AppController(
        store: old,
        tracker: NativeTracker(),
        clock: () => at,
      );
      addTearDown(updated.dispose);
      await updated.initialize(poll: false);
      return updated.rules.single;
    }

    test('what a profile changed goes back to what the account has', () async {
      await left({'earned_block': true}, games(earned: false));
      await old.saveSetting('active_focus_profile', 'work');
      final rule = await start();
      expect(rule.focusBlock, isFalse);
      expect(rule.gatesEarnedTime, isTrue);
    });

    test('a rule that only tracks does again after a profile added it', () async {
      await left({'earned_block': false}, games(focus: true, earned: true));
      await old.saveSetting('active_focus_profile', 'work');
      final rule = await start();
      expect(rule.focusBlock, isTrue);
      expect(rule.gatesEarnedTime, isFalse);
    });

    test('a pending edit counts before what the account has', () async {
      await left({'earned_block': true}, games(earned: false));
      await old.saveSetting('active_focus_profile', 'work');
      await SharedState(old).queue(
        'rule',
        'games',
        SharedState.sharedRule(games(earned: false)),
      );
      expect((await start()).gatesEarnedTime, isFalse);
    });

    test('where the account does not say, a profile is not the answer', () async {
      await left({}, games());
      await old.saveSetting('active_focus_profile', '');
      expect((await start()).gatesEarnedTime, isTrue);
    });

    test('a rule that only tracks still does, whatever profile comes later', () async {
      await left({}, games());
      expect((await start()).gatesEarnedTime, isFalse);
      await old.saveSetting('active_focus_profile', 'work');
      expect((await start()).gatesEarnedTime, isFalse);
    });
  });

  test('a rule with a limit or set times that a profile leaves out opens during '
      'focus too', () async {
    await addGames();
    await c.saveFocusProfile(
      FocusProfile(id: 'play', name: 'Play', ruleIds: ['games']),
    );
    await c.applyFocusProfile('play');
    c.history = [focused];
    // Monday 18:00, after the video rule's set times.
    at = noon.add(const Duration(hours: 6));
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    ActivityRule rule(String id) => c.rules.firstWhere((r) => r.id == id);
    for (final (id, source) in [
      ('social', 'windows:discord.exe'),
      ('video', 'web:youtube.com'),
    ]) {
      expect(rule(id).blocks, isTrue);
      expect(rule(id).gatesEarnedTime, isTrue);
      expect(c.shutsDuringFocus(rule(id)), isFalse);
      expect(c.restrictionForSource(source), isNull);
    }
    expect(c.shutsDuringFocus(rule('games')), isTrue);
    expect(
      c.restrictionForSource('web:game.test'),
      'Focus session in progress',
    );
    // They still need earned minutes, and keep their own times.
    c.history = [];
    expect(
      c.restrictionForSource('windows:discord.exe'),
      AppController.noEarnedTime,
    );
    at = noon.add(const Duration(days: 7));
    expect(c.restrictionForSource('web:youtube.com'), 'Scheduled restriction');
  });
}
