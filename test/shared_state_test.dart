import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  late LocalStore store;
  late AppController controller;
  late SharedState shared;
  final now = DateTime.utc(2026, 11, 11, 12);
  Map<String, dynamic> rule(String name) => {
    'id': 'video',
    'name': name,
    'sources': ['web:example.com'],
    'daily_minutes': 30,
    'schedules': [],
  };
  Map<String, dynamic> record(
    String kind,
    String id,
    int revision,
    Map<String, dynamic>? value,
  ) => {'kind': kind, 'id': id, 'revision': revision, 'value': value};

  setUp(() async {
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    shared = SharedState(store, clock: () => now);
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });

  test('local edits and their durable outbox commit together; focus flags stay device-local', () async {
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:example.com'],
        focusBlock: true,
      ),
    );
    final change = (await shared.pending()).single;
    expect(change.kind, 'rule');
    expect(change.value!.containsKey('focus_block'), isFalse);
    await shared.accept(
      change,
      applied: true,
      record: record('rule', 'video', 1, change.value),
    );
    await shared.receive(record('rule', 'video', 2, rule('Renamed elsewhere')));
    await controller.reloadSharedState();
    expect(controller.rules.single.name, 'Renamed elsewhere');
    expect(controller.rules.single.focusBlock, isTrue);
    await shared.receive(
      record('rule', 'new', 3, {...rule('New remote rule'), 'id': 'new'}),
    );
    // New to this device, it blocks while focusing, as a rule made here does.
    expect((await store.rules()).last.focusBlock, isTrue);
  });

  test('a rule sent without an earned-time flag keeps the answer it has here', () async {
    Future<ActivityRule> receive(int revision, Map<String, Object?> value) async {
      await shared.receive(
        record('rule', 'video', revision, {
          ...rule('Video'),
          'daily_minutes': null,
          ...value,
        }),
      );
      return (await store.rules()).single;
    }

    expect((await receive(1, {})).earnedBlock, isTrue);
    expect((await receive(2, {'earned_block': false})).earnedBlock, isFalse);
    // Renamed by a version that leaves the flag out, then given a limit there.
    expect((await receive(3, {'name': 'Films'})).earnedBlock, isFalse);
    expect((await receive(4, {'daily_minutes': 30})).earnedBlock, isTrue);
  });

  test('a weekend limit is queued, received, kept through a conflict and removed on every device', () async {
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:example.com'],
        dailyMinutes: 30,
        weekendMinutes: 120,
      ),
    );
    final change = (await shared.pending()).single;
    expect(change.value!['daily_minutes'], 30);
    expect(change.value!['weekend_minutes'], 120);
    await shared.accept(
      change,
      applied: true,
      record: record('rule', 'video', 1, change.value),
    );
    await shared.receive(
      record('rule', 'video', 2, {...rule('Video'), 'weekend_minutes': 90}),
    );
    await controller.reloadSharedState();
    expect(controller.rules.single.weekendMinutes, 90);
    // Removed on another device: the key is gone from what it sends.
    await shared.receive(record('rule', 'video', 3, rule('Video')));
    await controller.reloadSharedState();
    expect(controller.rules.single.weekendMinutes, isNull);
    expect(controller.rules.single.dailyMinutes, 30);
    // Removed here: nothing is sent for it.
    await controller.saveRule(
      ActivityRule.fromJson({
        ...controller.rules.single.toJson(),
        'weekend_minutes': 60,
      }),
    );
    await controller.saveRule(
      ActivityRule.fromJson(
        {...controller.rules.single.toJson()}..remove('weekend_minutes'),
      ),
    );
    expect(
      (await shared.pending()).single.value,
      isNot(contains('weekend_minutes')),
    );
    await shared.accept(
      (await shared.pending()).single,
      applied: true,
      record: record('rule', 'video', 4, rule('Video')),
    );
    // An offline edit that conflicts keeps its weekend limit for review.
    await shared.queue('rule', 'video', {
      ...rule('Video'),
      'weekend_minutes': 45,
    });
    await shared.accept(
      (await shared.pending()).single,
      applied: false,
      record: record('rule', 'video', 5, {
        ...rule('Video'),
        'weekend_minutes': 150,
      }),
    );
    expect((await store.rules()).single.weekendMinutes, 150);
    final conflict = (await shared.conflicts()).single;
    expect(conflict.change.value!['weekend_minutes'], 45);
    await shared.resolveConflict(conflict.change.mutationId, retry: true);
    expect((await store.rules()).single.weekendMinutes, 45);
    expect((await shared.pending()).single.value!['weekend_minutes'], 45);
  });

  group('the moment an app was added', () {
    const added = '2026-11-11T12:00:00.000Z';
    const earlier = '2026-11-11T08:00:00.000Z';
    ActivityRule edit(List<String> sources, {int minutes = 30}) => ActivityRule(
      id: 'video',
      name: 'Video',
      sources: sources,
      dailyMinutes: minutes,
    );
    Future<Map<String, dynamic>> pendingValue() async =>
        (await shared.pending()).single.value!;

    test('goes up with the rule and is taken over from the account', () async {
      await controller.saveRule(edit(['web:example.com']));
      expect((await pendingValue())['counted_from'], {
        'web:example.com': added,
      });
      final change = (await shared.pending()).single;
      await shared.accept(
        change,
        applied: true,
        record: record('rule', 'video', 1, change.value),
      );
      await shared.receive(
        record('rule', 'video', 2, {
          ...rule('Video'),
          'counted_from': {'web:example.com': earlier},
        }),
      );
      expect((await store.rules()).single.countedFrom, {
        'web:example.com': DateTime.parse(earlier),
      });
    });

    test('older than two days is not sent any more', () async {
      await shared.receive(
        record('rule', 'video', 1, {
          ...rule('Video'),
          'sources': ['web:example.com', 'web:new.test'],
          'counted_from': {
            'web:example.com': '2026-11-09T11:59:00.000Z',
            'web:new.test': earlier,
          },
        }),
      );
      await controller.reloadSharedState();
      await controller.saveRule(edit(['web:example.com', 'web:new.test'], minutes: 40));
      expect((await pendingValue())['counted_from'], {'web:new.test': earlier});
    });

    test('alone never makes a device-only change an upload', () async {
      await shared.receive(
        record('rule', 'video', 1, {
          ...rule('Video'),
          'sources': ['web:example.com', 'web:new.test'],
          'earned_block': true,
          // PostgreSQL sorts keys its own way.
          'counted_from': {
            'web:new.test': earlier,
            'web:example.com': '2026-11-01T08:00:00.000Z',
          },
        }),
      );
      await controller.reloadSharedState();
      await controller.saveRule(
        ActivityRule.fromJson({
          ...controller.rules.single.toJson(),
          'focus_block': false,
        }),
      );
      expect(controller.rules.single.focusBlock, isFalse);
      expect(await shared.pending(), isEmpty);
    });

    test('is dropped by version 1.17.0, and all of the day counts again '
        'without a conflict', () async {
      await controller.saveRule(edit(['web:example.com']));
      final change = (await shared.pending()).single;
      await shared.accept(
        change,
        applied: true,
        record: record('rule', 'video', 1, change.value),
      );
      await controller.reloadSharedState();
      await shared.receive(
        record('rule', 'video', 2, {
          ...change.value!,
          'name': 'Renamed there',
        }..remove('counted_from')),
      );
      await controller.reloadSharedState();
      expect(controller.rules.single.name, 'Renamed there');
      expect(controller.rules.single.countedFrom, isEmpty);
      expect(await shared.pending(), isEmpty);
      expect(await shared.conflicts(), isEmpty);
      // Saving here keeps counting the whole day; only a new app gets one.
      final opened = controller.rules.single;
      await controller.saveRule(
        edit(['web:example.com', 'web:new.test']),
        opened: opened,
        baseRevision: controller.ruleRevision('video'),
      );
      expect((await pendingValue())['counted_from'], {'web:new.test': added});
      expect((await shared.pending()).single.baseRevision, 2);
    });

    test('is now for what a saved edit adds when it is used', () async {
      await shared.receive(
        record('rule', 'video', 1, {
          ...rule('Video'),
          'counted_from': {'web:example.com': earlier},
        }),
      );
      await shared.queue('rule', 'video', {
        ...rule('Offline'),
        'sources': ['web:example.com', 'web:new.test'],
        'counted_from': {
          'web:example.com': earlier,
          'web:new.test': '2026-11-11T09:00:00.000Z',
        },
      }, baseRevision: 0);
      await shared.accept(
        (await shared.pending()).single,
        applied: false,
        record: record('rule', 'video', 1, {
          ...rule('Video'),
          'counted_from': {'web:example.com': earlier},
        }),
      );
      final conflict = (await shared.conflicts()).single;
      await shared.resolveConflict(conflict.change.mutationId, retry: true);
      const moments = {'web:example.com': earlier, 'web:new.test': added};
      expect((await pendingValue())['counted_from'], moments);
      expect((await store.rules()).single.toJson()['counted_from'], moments);
    });

    test('is kept through a removal on another device', () async {
      Map<String, dynamic> value(List<String> sources) => {
        ...rule('Video'),
        'sources': sources,
        'counted_from': {'web:example.com': earlier},
      };
      await shared.receive(
        record('rule', 'video', 1, value(['web:example.com', 'web:day.test'])),
      );
      // Taken out there, then the whole rule deleted there.
      await shared.receive(
        record('rule', 'video', 2, value(['web:example.com'])),
      );
      await shared.receive(record('rule', 'video', 3, null));
      await controller.reloadSharedState();
      await controller.saveRule(
        ActivityRule(
          id: 'here',
          name: 'Here',
          sources: ['web:example.com', 'web:day.test', 'web:new.test'],
        ),
      );
      expect((await pendingValue())['counted_from'], {
        'web:example.com': earlier,
        'web:new.test': added,
      });
    });

    test('is kept when a saved edit puts back what was removed', () async {
      await shared.receive(
        record('rule', 'video', 1, {
          ...rule('Video'),
          'counted_from': {'web:example.com': earlier},
        }),
      );
      await shared.queue('rule', 'video', {
        ...rule('Offline'),
        'sources': ['web:example.com', 'web:new.test'],
      }, baseRevision: 1);
      await shared.accept(
        (await shared.pending()).single,
        applied: false,
        record: record('rule', 'video', 2, null),
      );
      expect(await store.rules(), isEmpty);
      final conflict = (await shared.conflicts()).single;
      await shared.resolveConflict(conflict.change.mutationId, retry: true);
      const moments = {'web:example.com': earlier, 'web:new.test': added};
      expect((await pendingValue())['counted_from'], moments);
      expect((await store.rules()).single.toJson()['counted_from'], moments);
    });

    test('moved by a wrong clock does not turn an edit into a conflict', () async {
      await shared.receive(
        record('rule', 'video', 1, {
          ...rule('Video'),
          'earned_block': true,
          'counted_from': {'web:example.com': '2026-11-12T12:00:00.000Z'},
        }),
      );
      await controller.reloadSharedState();
      final opened = controller.rules.single;
      await store.saveSetting('cloud_owner', 'someone');
      expect(await shared.settleMoments(), isFalse);
      expect(await shared.settleMoments(serverNow: now), isTrue);
      final settled = (await shared.pending()).single;
      expect(settled.value!['counted_from'], {'web:example.com': added});
      expect(settled.bootstrap, isTrue);
      await shared.accept(
        settled,
        applied: true,
        record: record('rule', 'video', 2, settled.value),
      );
      await controller.saveRule(
        edit(['web:example.com'], minutes: 45),
        opened: opened,
        baseRevision: 1,
      );
      final change = (await shared.pending()).single;
      expect(change.baseRevision, 2);
      expect(change.value!['counted_from'], {'web:example.com': added});
    });
  });

  test('an acknowledgement cannot erase an edit made while the old upload was in flight', () async {
    await shared.queue('rule', 'video', rule('First'));
    final old = (await shared.pending()).single;
    await shared.queue('rule', 'video', rule('Second'));
    await shared.accept(
      old,
      applied: true,
      record: record('rule', 'video', 10, old.value),
    );
    final pending = (await shared.pending()).single;
    expect(pending.value!['name'], 'Second');
    expect(pending.baseRevision, 10);
  });

  test('a conflicting rule is kept for review and never silently overwrites confirmed policy', () async {
    await shared.queue('rule', 'video', rule('Offline edit'));
    final local = (await shared.pending()).single;
    await shared.accept(
      local,
      applied: false,
      record: record('rule', 'video', 7, rule('Confirmed elsewhere')),
    );
    expect((await store.rules()).single.name, 'Confirmed elsewhere');
    expect(await shared.pending(), isEmpty);
    final conflict = (await shared.conflicts()).single;
    expect(conflict.change.value!['name'], 'Offline edit');
    expect(conflict.confirmedValue!['name'], 'Confirmed elsewhere');
    await shared.resolveConflict(conflict.change.mutationId, retry: true);
    expect((await shared.pending()).single.baseRevision, 7);
    expect((await store.rules()).single.name, 'Offline edit');
  });

  test('the same edit made on two devices is no conflict', () async {
    final rule = ActivityRule(
      id: 'rule',
      name: 'Video',
      sources: ['web:youtube.com'],
      dailyMinutes: 30,
      countedFrom: {'web:youtube.com': DateTime.utc(2026, 11, 10, 8)},
    );
    await store.saveRules([rule]);
    await shared.queue('rule', rule.id, SharedState.sharedRule(rule));
    final change = (await shared.pending()).single;
    await shared.accept(
      change,
      applied: false,
      record: record('rule', rule.id, 7, {
        ...SharedState.sharedRule(rule),
        'counted_from': {'web:youtube.com': '2026-11-10T07:00:00.000Z'},
      }),
    );
    expect(await shared.conflicts(), isEmpty);
    expect(await shared.pending(), isEmpty);

    await shared.queue('setting', 'strict_mode', {'enabled': true});
    await shared.accept(
      (await shared.pending()).single,
      applied: false,
      record: record('setting', 'strict_mode', 8, {'enabled': true}),
    );
    expect(await shared.conflicts(), isEmpty);

    // Deleted here, changed there: still for review.
    await shared.queue('rule', rule.id, null);
    await shared.accept(
      (await shared.pending()).single,
      applied: false,
      record: record('rule', rule.id, 9, SharedState.sharedRule(rule)),
    );
    expect(await shared.conflicts(), hasLength(1));
  });

  test('new devices adopt the account timezone without a spurious bootstrap conflict', () async {
    await shared.seed();
    final timezone = (await shared.pending()).singleWhere(
      (c) => c.kind == 'setting',
    );
    await shared.accept(
      timezone,
      applied: false,
      record: record('setting', 'timezone', 5, {
        'timezone': 'America/New_York',
      }),
    );
    expect(await store.setting('timezone'), 'America/New_York');
    expect(await shared.conflicts(), isEmpty);
  });

  test('the confirmed shared focus session replaces and trims a competing local session', () async {
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    final local = controller.session!;
    final other = FocusSession(
      id: 'other-device',
      phase: SessionPhase.rest,
      start: now.subtract(const Duration(seconds: 5)),
      end: now.add(const Duration(minutes: 5)),
      label: 'Break',
    );
    final focus = (await shared.pending()).singleWhere(
      (c) => c.kind == 'focus',
    );
    await shared.accept(
      focus,
      applied: false,
      record: record('focus', 'active', 4, other.toJson()),
    );
    await controller.reloadSharedState();
    expect(controller.session!.id, other.id);
    final row = await store
        .customSelect(
          'SELECT value FROM sessions WHERE id=?',
          variables: [Variable(local.id)],
        )
        .getSingleOrNull();
    if (row != null) {
      final stopped = FocusSession.fromJson(
        jsonDecode(row.read<String>('value')) as Map<String, dynamic>,
      );
      expect(stopped.end.isAfter(now), isFalse);
    }
    expect(await store.setting('shared_notice'), contains('another device'));
  });

  test('replaying an older focus acknowledgement cannot resurrect shortened history', () async {
    final planned = FocusSession(
      id: 'shared',
      phase: SessionPhase.focus,
      start: now.subtract(const Duration(minutes: 10)),
      end: now.add(const Duration(minutes: 15)),
    );
    await shared.receive(record('focus', 'active', 1, planned.toJson()));
    final stopped = planned.finish(now.subtract(const Duration(minutes: 1)));
    await shared.receive(record('session', 'shared', 2, stopped.toJson()));
    await shared.receive(record('focus', 'active', 1, planned.toJson()));
    await controller.reloadSharedState();
    expect(controller.session!.end, stopped.end);
    expect(controller.history.single.end, stopped.end);
  });

  test('remote tombstones remove rules but an unacknowledged newer local edit is preserved', () async {
    await shared.receive(record('rule', 'video', 1, rule('Original')));
    await shared.queue('rule', 'video', rule('Pending'));
    await shared.receive(record('rule', 'video', 2, null));
    expect((await shared.pending()).single.value!['name'], 'Pending');
    final pending = (await shared.pending()).single;
    await shared.accept(
      pending,
      applied: false,
      record: record('rule', 'video', 2, null),
    );
    expect(await store.rules(), isEmpty);
    expect(await shared.conflicts(), hasLength(1));
  });

  test(
    'normal download of a newer focus session does not truncate an already-confirmed prior session under clock skew',
    () async {
      final first = FocusSession(
        id: 'session-1',
        phase: SessionPhase.focus,
        start: now.subtract(const Duration(minutes: 20)),
        // Server clock is 5 minutes ahead of this device's `now`.
        end: now.add(const Duration(minutes: 5)),
      );
      final second = FocusSession(
        id: 'session-2',
        phase: SessionPhase.focus,
        start: now.add(const Duration(minutes: 6)),
        end: now.add(const Duration(minutes: 31)),
      );
      await shared.receive(record('focus', 'active', 1, first.toJson()));
      await shared.receive(record('focus', 'active', 2, second.toJson()));
      await controller.reloadSharedState();
      expect(controller.session!.id, second.id);
      final savedFirst = controller.history.singleWhere(
        (s) => s.id == first.id,
      );
      expect(savedFirst.end, first.end);
    },
  );
}
