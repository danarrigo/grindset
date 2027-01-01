import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../core/activity.dart';
import '../core/focus_session.dart';
import 'local_store.dart';

class SharedChange {
  const SharedChange({
    required this.kind,
    required this.id,
    required this.mutationId,
    required this.baseRevision,
    required this.value,
    this.bootstrap = false,
  });
  final String kind;
  final String id;
  final String mutationId;
  final int baseRevision;
  final Map<String, dynamic>? value;
  final bool bootstrap;

  /// When the session this change is about started; null for anything else.
  DateTime? get start => kind == 'focus' || kind == 'session'
      ? DateTime.tryParse('${value?['started_at']}')
      : null;
  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    'mutation_id': mutationId,
    'base_revision': baseRevision,
    'value': value,
  };
  factory SharedChange.fromRow(QueryRow row) => SharedChange(
    kind: row.read<String>('kind'),
    id: row.read<String>('id'),
    mutationId: row.read<String>('mutation_id'),
    baseRevision: row.read<int>('base_revision'),
    value: _decode(row.readNullable<String>('value')),
    bootstrap: row.read<int>('bootstrap') != 0,
  );
}

class SharedConflict {
  const SharedConflict({
    required this.change,
    required this.confirmedValue,
    required this.confirmedRevision,
  });
  final SharedChange change;
  final Map<String, dynamic>? confirmedValue;
  final int confirmedRevision;
}

Map<String, dynamic>? _decode(String? value) =>
    value == null ? null : jsonDecode(value) as Map<String, dynamic>;
String? _encode(Map<String, dynamic>? value) =>
    value == null ? null : jsonEncode(value);

bool _sameJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _sameJson(a[key], b[key]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Whether two devices made the same change, so there is nothing to review.
/// Since when a rule counts is no edit of its own.
bool _sameEdit(Object? a, Object? b) {
  Object? bare(Object? value) => value is Map
      ? {
          for (final MapEntry(:key, :value) in value.entries)
            if (key != 'counted_from') key: value,
        }
      : value;
  return _sameJson(bare(a), bare(b));
}

/// Durable compare-and-set state, separate from append/extend-only usage sync.
/// Confirmed policy wins conflicts; losing edits remain available for review.
class SharedState {
  SharedState(this.store, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final LocalStore store;
  final DateTime Function() _clock;
  final _uuid = const Uuid();
  DateTime get _now => _clock().toUtc();

  Future<int> revision(String kind, String id) async {
    final row = await store
        .customSelect(
          'SELECT revision FROM sync_entities WHERE kind=? AND id=?',
          variables: [Variable(kind), Variable(id)],
        )
        .getSingleOrNull();
    return row?.read<int>('revision') ?? 0;
  }

  /// The revision an edit of [opened], a rule as this device showed it, is
  /// based on. [openedRevision] can be behind: a sync confirms a rule before
  /// the app reloads its revision. When neither what is confirmed nor what
  /// waits here is what was opened, another device changed it, and the old
  /// revision keeps the edit as a conflict. A moment alone is no such change:
  /// saving takes the newest ones.
  Future<int> editRevision(ActivityRule opened, int openedRevision) async {
    for (final (table, column) in const [
      ('sync_entities', 'revision'),
      ('sync_outbox', 'base_revision'),
    ]) {
      final row = await store
          .customSelect(
            "SELECT $column AS revision,value FROM $table WHERE kind='rule' AND id=?",
            variables: [Variable(opened.id)],
          )
          .getSingleOrNull();
      if (row != null &&
          _sameJson(
            _decode(row.readNullable<String>('value'))?..remove('counted_from'),
            sharedRule(opened)..remove('counted_from'),
          )) {
        return row.read<int>('revision');
      }
    }
    return openedRevision;
  }

  Future<void> queue(
    String kind,
    String id,
    Map<String, dynamic>? value, {
    bool bootstrap = false,
    int? baseRevision,
  }) => store.transaction(() async {
    await store.customStatement(
      '''INSERT INTO sync_outbox(kind,id,mutation_id,base_revision,value,bootstrap) VALUES(?,?,?,?,?,?)
      ON CONFLICT(kind,id) DO UPDATE SET mutation_id=excluded.mutation_id,base_revision=excluded.base_revision,value=excluded.value,bootstrap=excluded.bootstrap''',
      [
        kind,
        id,
        _uuid.v4(),
        baseRevision ?? await revision(kind, id),
        _encode(value),
        bootstrap ? 1 : 0,
      ],
    );
  });

  Future<List<SharedChange>> pending({
    bool focusOnly = false,
    bool excludeFocus = false,
  }) async {
    final rows = await store
        .customSelect(
          'SELECT * FROM sync_outbox ${focusOnly
              ? "WHERE kind='focus'"
              : excludeFocus
              ? "WHERE kind<>'focus'"
              : ''} ORDER BY kind,id',
        )
        .get();
    return rows.map(SharedChange.fromRow).toList();
  }

  static const _maxSettledPauses = 50;

  Future<List<String>> _settledPauses() async =>
      [...jsonDecode(await store.setting('settled_pauses') ?? '[]') as List]
          .whereType<String>()
          .toList();

  /// Remembers that this device ended or resumed the pause after the part
  /// [sessionId], so [unsentFocusEnd] may send that end.
  Future<void> rememberSettledPause(String sessionId) async {
    final settled = [...await _settledPauses(), sessionId];
    await store.saveSetting(
      'settled_pauses',
      jsonEncode(
        settled.skip(math.max(0, settled.length - _maxSettledPauses)).toList(),
      ),
    );
  }

  /// Remembers that the session in [change] waits for the server's clock, and
  /// once it is over by this device's clock, that its time was spent.
  Future<void> rememberWaitingFocus(SharedChange change) async {
    final id = change.value?['id'] as String?;
    if (id == null) return;
    if (await store.setting('waiting_focus') != id) {
      await store.saveSetting('waiting_focus', id);
    }
    final end = DateTime.tryParse('${change.value?['ended_at']}');
    if (end != null &&
        !end.isAfter(_now) &&
        await store.setting('waited_focus') != id) {
      await store.saveSetting('waited_focus', id);
    }
  }

  /// Whether the pending focus start got its time from a clock that is or
  /// was too fast. [ahead] says that this device's clock is so now.
  Future<bool> startedOnFastClock({required bool ahead}) async {
    final next = (await pending(focusOnly: true)).firstOrNull;
    final start = next?.start;
    if (start == null) return false;
    return ahead ||
        start.isAfter(_now) ||
        await store.setting('waiting_focus') == next!.value!['id'];
  }

  /// Whether the server would let [next] lose to the confirmed session only
  /// because that one, over before [next] started, ends more than a minute
  /// after [serverNow].
  Future<bool> waitsForLastEnd(SharedChange next, DateTime serverNow) async {
    final row = await store
        .customSelect(
          "SELECT value FROM sync_entities WHERE kind='focus' AND id='active'",
        )
        .getSingleOrNull();
    final value = _decode(row?.readNullable<String>('value'));
    final start = next.start;
    if (value == null || start == null) return false;
    final FocusSession last;
    final FocusSession started;
    try {
      last = FocusSession.fromJson(value);
      started = FocusSession.fromJson(next.value!);
    } on Object {
      return false;
    }
    if (last.id == started.id ||
        (value['paused_left_ms'] != null && last.rootId != started.rootId)) {
      return false;
    }
    return !last.end.isAfter(start) &&
        last.end.isAfter(serverNow.add(const Duration(minutes: 1)));
  }

  /// The end of the confirmed session this device stopped before starting
  /// its pending one, when that end never reached the server: the pending
  /// start replaced it in the outbox. For a start from a fast clock,
  /// [serverNow] decides whether the confirmed session is still running.
  Future<SharedChange?> unsentFocusEnd({DateTime? serverNow}) async {
    final next = (await pending(focusOnly: true)).firstOrNull;
    final confirmed = await store
        .customSelect(
          "SELECT revision,value FROM sync_entities WHERE kind='focus' AND id='active'",
        )
        .getSingleOrNull();
    if (next?.value == null || confirmed == null) return null;
    final revision = confirmed.read<int>('revision');
    final currentValue = _decode(confirmed.readNullable<String>('value'));
    if (currentValue == null || next!.baseRevision != revision) return null;
    final FocusSession current;
    final FocusSession started;
    final FocusSession ended;
    SharedChange end(Map<String, dynamic> value) => SharedChange(
      kind: 'focus',
      id: 'active',
      mutationId: _uuid.v5(
        Namespace.url.value,
        'grindset:focus-end:${value['id']}:$revision:${value['ended_at']}',
      ),
      baseRevision: revision,
      value: value,
    );
    try {
      current = FocusSession.fromJson(currentValue);
      started = FocusSession.fromJson(next.value!);
      if (currentValue['paused_left_ms'] != null) {
        // The server takes a resumed part of the same session as it is.
        return started.rootId != current.rootId &&
                (await _settledPauses()).contains(current.id)
            ? end({...currentValue}..remove('paused_left_ms'))
            : null;
      }
      final row = await store
          .customSelect(
            'SELECT value FROM sessions WHERE id=?',
            variables: [Variable(current.id)],
          )
          .getSingleOrNull();
      if (row == null) return null;
      ended = FocusSession.fromJson(_decode(row.read<String>('value'))!);
    } on Object {
      return null;
    }
    final now = _now;
    if (started.id == current.id ||
        !current.end.isAfter(serverNow ?? now) ||
        ended.phase != current.phase ||
        ended.start != current.start ||
        !ended.end.isBefore(current.end) ||
        (serverNow == null && ended.end.isAfter(now)) ||
        started.start.isBefore(ended.end)) {
      return null;
    }
    return end(ended.toJson());
  }

  Future<List<SharedConflict>> conflicts() async {
    final rows = await store.customSelect(
      '''SELECT c.kind,c.id,c.mutation_id,c.remote_revision AS base_revision,c.value,0 AS bootstrap,
      e.value AS confirmed_value,coalesce(e.revision,c.remote_revision) AS confirmed_revision
      FROM sync_conflicts c LEFT JOIN sync_entities e ON e.kind=c.kind AND e.id=c.id ORDER BY c.kind,c.id''',
    ).get();
    return rows
        .map(
          (row) => SharedConflict(
            change: SharedChange.fromRow(row),
            confirmedValue: _decode(
              row.readNullable<String>('confirmed_value'),
            ),
            confirmedRevision: row.read<int>('confirmed_revision'),
          ),
        )
        .toList();
  }

  /// What the account has for it, or will have once this device's own edit is
  /// uploaded.
  Future<Map<String, dynamic>?> latest(String kind, String id) async {
    for (final table in const ['sync_outbox', 'sync_entities']) {
      final row = await store
          .customSelect(
            'SELECT value FROM $table WHERE kind=? AND id=?',
            variables: [Variable(kind), Variable(id)],
          )
          .getSingleOrNull();
      if (row != null) return _decode(row.readNullable<String>('value'));
    }
    return null;
  }

  Future<void> rememberFocusFlag(ActivityRule rule) async {
    final flags =
        _decode(await store.setting('focus_flags')) ?? <String, dynamic>{};
    flags[rule.id] = rule.focusBlock;
    await store.saveSetting('focus_flags', jsonEncode(flags));
  }

  static Map<String, dynamic> sharedRule(ActivityRule rule) => {
    ...Map<String, dynamic>.from(rule.toJson())..remove('focus_block'),
    'earned_block': rule.gatesEarnedTime,
  };

  /// Replaces the rules, and remembers on this device what stops needing
  /// earned minutes: added again today, it counts from the same moment.
  Future<void> saveRules(List<ActivityRule> next) async {
    final stopped = stoppedAfter(
      await _stoppedToday(),
      await store.rules(),
      next,
      _now,
    );
    if (stopped.isNotEmpty || await store.setting(_stoppedKey) != null) {
      await store.saveSetting(
        _stoppedKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in stopped.entries)
            key: {
              'from': value.from?.toIso8601String(),
              'until': value.until.toIso8601String(),
            },
        }),
      );
    }
    await store.saveRules(next);
  }

  static const _stoppedKey = 'stopped_counting';

  Future<StoppedCounting> _stoppedToday() async {
    try {
      return stoppedToday(
        {
          for (final MapEntry(:key, :value)
              in (_decode(await store.setting(_stoppedKey)) ?? const {})
                  .entries)
            key: (
              from: value['from'] == null
                  ? null
                  : DateTime.parse(value['from'] as String).toUtc(),
              until: DateTime.parse(value['until'] as String).toUtc(),
            ),
        },
        _now,
        tz.getLocation(await store.setting('timezone') ?? 'UTC'),
      );
    } on Object {
      return const {};
    }
  }

  /// The [ActivityRule.countedFrom] [rule] gets when it is saved now.
  Future<Map<String, DateTime>> momentsFor(ActivityRule rule) async {
    final rules = await store.rules();
    return countedFromAfter(
      rule,
      rules.where((r) => r.id == rule.id).firstOrNull,
      _now,
      others: rules.where((r) => r.id != rule.id),
      stopped: await _stoppedToday(),
    );
  }

  /// Moves moments a wrong clock put in the future to now, for every device.
  /// With an account that takes [serverNow]: a slow clock here must not move
  /// a right moment. A device whose own clock is still fast keeps its moments,
  /// as they fit the times it records. Returns whether any moved.
  Future<bool> settleMoments({DateTime? serverNow}) => store.transaction(
    () async {
      final now = serverNow != null && serverNow.isAfter(_now)
          ? serverNow
          : _now;
      final latest = now.add(_allowedAhead);
      bool wrong(DateTime moment) => moment.isAfter(latest);
      final rules = await store.rules();
      if (!rules.any((r) => r.countedFrom.values.any(wrong)) ||
          (serverNow == null && await store.setting('cloud_owner') != null)) {
        return false;
      }
      final next = <ActivityRule>[];
      for (final rule in rules) {
        if (!rule.countedFrom.values.any(wrong)) {
          next.add(rule);
          continue;
        }
        final settled = withCountedFrom(rule, {
          for (final MapEntry(:key, :value) in rule.countedFrom.entries)
            key: wrong(value) ? now : value,
        });
        next.add(settled);
        final waiting = (await pending())
            .where((c) => c.kind == 'rule' && c.id == rule.id)
            .firstOrNull;
        // Nobody edited anything, so losing to another device needs no review.
        await queue(
          'rule',
          rule.id,
          sharedRule(settled),
          bootstrap: waiting?.bootstrap ?? true,
          baseRevision: waiting?.baseRevision,
        );
      }
      await store.saveRules(next);
      return true;
    },
  );

  static const _allowedAhead = Duration(minutes: 1);

  /// Whether this device has joined its account's shared state yet.
  Future<bool> seeded() async => await store.setting('shared_seeded') == 'true';

  /// Joins the account: queues this device's state for upload, once.
  /// [accountRules] are the sources of the account's rules. A rule made here
  /// before signing in whose sources they all cover only repeats one, so it
  /// is dropped and the account's version arrives instead.
  Future<void> seed({List<List<String>> accountRules = const []}) =>
      store.transaction(() async {
        if (await seeded()) return;
        // Settings made before signing in were this device's setup, not edits
        // to the account: where the account has its own, it wins quietly.
        await store.customStatement(
          "UPDATE sync_outbox SET bootstrap=1 WHERE kind='setting'",
        );
        Future<void> seedOne(
          String kind,
          String id,
          Map<String, dynamic> value, {
          bool bootstrap = true,
        }) async {
          final queued = await store
              .customSelect(
                'SELECT 1 FROM sync_outbox WHERE kind=? AND id=?',
                variables: [Variable(kind), Variable(id)],
              )
              .getSingleOrNull();
          if (queued == null && await revision(kind, id) == 0) {
            await queue(kind, id, value, bootstrap: bootstrap);
          }
        }

        final rules = await store.rules();
        final kept = <ActivityRule>[];
        for (final rule in rules) {
          final repeats =
              await revision('rule', rule.id) == 0 &&
              rule.sources.every(
                (source) => accountRules.any(
                  (sources) => sources.any((s) => matchesSource(s, source)),
                ),
              );
          if (repeats) {
            await store.customStatement(
              "DELETE FROM sync_outbox WHERE kind='rule' AND id=?",
              [rule.id],
            );
            continue;
          }
          kept.add(rule);
          await rememberFocusFlag(rule);
          await seedOne('rule', rule.id, sharedRule(rule), bootstrap: false);
        }
        if (kept.length != rules.length) await saveRules(kept);
        await seedOne('setting', 'timezone', {
          'timezone': await store.setting('timezone') ?? 'UTC',
        });
        final strict = await store.setting('strict_mode');
        if (strict != null) {
          await seedOne('setting', 'strict_mode', {
            'enabled': strict == 'true',
          });
        }
        final focusHours = await store.setting('focus_hours');
        if (focusHours != null) {
          final saved = await store.setting('focus_hours_saved');
          final schedules = jsonDecode(focusHours) as List;
          final events = await store.setting('focus_hours_events') ?? '[]';
          final skips = await store.setting('focus_hours_skips') ?? '[]';
          await seedOne('setting', 'focus_hours', {
            'schedules': schedules,
            if (schedules.isEmpty && saved != null && saved != '[]')
              'saved': jsonDecode(saved),
            if (events != '[]') 'events': jsonDecode(events),
            if (skips != '[]') 'skips': jsonDecode(skips),
          });
        }
        final active = _decode(await store.setting('active_session'));
        if (active != null) {
          final pausedRaw = _decode(await store.setting('paused_focus'));
          final seededFocus = Map<String, dynamic>.from(active);
          if (pausedRaw != null) {
            try {
              final paused = PausedFocus.fromJson(pausedRaw);
              final activeSession = FocusSession.fromJson(active);
              if (paused.id == activeSession.rootId) {
                seededFocus['paused_left_ms'] = paused.left.inMilliseconds;
              }
            } on Object {
              // Ignore corrupt paused_focus when seeding.
            }
          }
          await seedOne('focus', 'active', seededFocus, bootstrap: false);
        }
        for (final row
            in await store.customSelect('SELECT value FROM sessions').get()) {
          final session = _decode(row.read<String>('value'))!;
          await seedOne('session', session['id'] as String, session);
        }
        await store.saveSetting('shared_seeded', 'true');
      });

  Future<void> accept(
    SharedChange change, {
    required bool applied,
    required Map<String, dynamic> record,
  }) => store.transaction(() async {
    if (record['kind'] != change.kind || record['id'] != change.id) {
      throw const FormatException(
        'A sync acknowledgement changed entity identity.',
      );
    }
    final pending = await store
        .customSelect(
          'SELECT mutation_id FROM sync_outbox WHERE kind=? AND id=?',
          variables: [Variable(change.kind), Variable(change.id)],
        )
        .getSingleOrNull();
    final same = pending?.read<String>('mutation_id') == change.mutationId;
    // Another device confirmed the very change we made, e.g. both ended the
    // same long pause: nothing of ours was lost.
    final lostFocus =
        same &&
        !applied &&
        change.kind == 'focus' &&
        !_sameJson(change.value, record['value']);
    if (same) {
      if (!applied &&
          !change.bootstrap &&
          {'rule', 'setting'}.contains(change.kind) &&
          !_sameEdit(change.value, record['value'])) {
        await store.customStatement(
          'INSERT OR REPLACE INTO sync_conflicts(mutation_id,kind,id,value,remote_revision) VALUES(?,?,?,?,?)',
          [
            change.mutationId,
            change.kind,
            change.id,
            _encode(change.value),
            record['revision'],
          ],
        );
      }
      if (lostFocus) {
        await store.saveSetting(
          'shared_notice',
          'Focus changed on another device. The confirmed shared session is now shown; elapsed local focus is kept in history.',
        );
      }
      await store.customStatement(
        'DELETE FROM sync_outbox WHERE mutation_id=?',
        [change.mutationId],
      );
    } else if (applied) {
      // Rebase a newer local snapshot only over our own acknowledged predecessor.
      await store.customStatement(
        'UPDATE sync_outbox SET base_revision=? WHERE kind=? AND id=? AND base_revision=?',
        [record['revision'], change.kind, change.id, change.baseRevision],
      );
    }
    await _receive(record, trimUnconfirmedFocus: lostFocus);
  });

  Future<void> receive(Map<String, dynamic> record) =>
      store.transaction(() => _receive(record));

  Future<void> _receive(
    Map<String, dynamic> record, {
    bool trimUnconfirmedFocus = false,
  }) async {
    final kind = record['kind'] as String;
    final id = record['id'] as String;
    final remoteRevision = record['revision'] as int;
    if (!{'rule', 'setting', 'focus', 'session'}.contains(kind) ||
        remoteRevision <= 0) {
      throw const FormatException('Invalid shared state revision.');
    }
    var value = record['value'] == null
        ? null
        : Map<String, dynamic>.from(record['value'] as Map);
    final existing = await store
        .customSelect(
          'SELECT revision,value FROM sync_entities WHERE kind=? AND id=?',
          variables: [Variable(kind), Variable(id)],
        )
        .getSingleOrNull();
    if (existing != null && existing.read<int>('revision') > remoteRevision) {
      value = _decode(existing.readNullable<String>('value'));
    } else {
      await store.customStatement(
        'INSERT INTO sync_entities(kind,id,revision,value) VALUES(?,?,?,?) ON CONFLICT(kind,id) DO UPDATE SET revision=excluded.revision,value=excluded.value',
        [kind, id, remoteRevision, _encode(value)],
      );
    }
    final pending = await store
        .customSelect(
          'SELECT 1 FROM sync_outbox WHERE kind=? AND id=?',
          variables: [Variable(kind), Variable(id)],
        )
        .getSingleOrNull();
    if (pending == null) {
      await _apply(
        kind,
        id,
        value,
        trimUnconfirmedFocus: trimUnconfirmedFocus,
      );
    }
  }

  Future<FocusSession> _history(FocusSession session) async {
    final row = await store
        .customSelect(
          'SELECT value FROM sessions WHERE id=?',
          variables: [Variable(session.id)],
        )
        .getSingleOrNull();
    final previous = row == null
        ? null
        : FocusSession.fromJson(_decode(row.read<String>('value'))!);
    if (previous != null &&
        (previous.start != session.start || previous.phase != session.phase)) {
      throw const FormatException('Session identity is immutable.');
    }
    final effective = previous != null && previous.end.isBefore(session.end)
        ? previous
        : session;
    await store.customStatement(
      'INSERT INTO sessions(id,value) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET value=excluded.value',
      [effective.id, jsonEncode(effective.toJson())],
    );
    return effective;
  }

  Future<void> _apply(
    String kind,
    String id,
    Map<String, dynamic>? value, {
    bool trimUnconfirmedFocus = false,
  }) async {
    switch (kind) {
      case 'rule':
        final rules = await store.rules();
        final previous = rules.where((r) => r.id == id).firstOrNull;
        final flags = _decode(await store.setting('focus_flags'));
        final next = rules.where((r) => r.id != id).toList();
        if (value != null) {
          if (value['id'] != id) {
            throw const FormatException('A rule changed identity.');
          }
          final rule = ActivityRule.fromJson({
            ...value,
            // New here, it blocks while focusing, as a rule made here does.
            'focus_block':
                previous?.focusBlock ?? (flags?[id] as bool?) ?? true,
          });
          next.add(
            ActivityRule.fromJson({
              ...rule.toJson(),
              // Rules last saved before 1.8.0 don't say. The focus choice of
              // one device must not decide it.
              'earned_block':
                  rule.earnedBlock ??
                  (rule.dailyMinutes != null ||
                      rule.schedules.isNotEmpty ||
                      (previous?.gatesEarnedTime ?? true)),
            }),
          );
        }
        await saveRules(next);
      case 'setting' when id == 'strict_mode':
        if (value == null || value['enabled'] is! bool) {
          throw const FormatException('Invalid strict mode.');
        }
        await store.saveSetting('strict_mode', '${value['enabled']}');
      case 'setting' when id == 'focus_hours':
        if (value == null || value['schedules'] is! List) {
          throw const FormatException('Invalid Lock hours.');
        }
        final encoded = jsonEncode(value['schedules']);
        decodeFocusHours(encoded); // Rejects invalid windows before saving.
        // Older versions send no "saved" times; keep this device's then.
        final saved = (value['schedules'] as List).isNotEmpty
            ? encoded
            : value['saved'] is List
            ? jsonEncode(value['saved'])
            : null;
        if (saved != null) decodeFocusHours(saved);
        // Older versions send neither, and know only the weekly times.
        final events = jsonEncode(value['events'] ?? const []);
        final skips = jsonEncode(value['skips'] ?? const []);
        decodeLockEvents(events);
        decodeScheduleSkips(skips);
        await store.saveSetting('focus_hours', encoded);
        await store.saveSetting('focus_hours_events', events);
        await store.saveSetting('focus_hours_skips', skips);
        if (saved != null) await store.saveSetting('focus_hours_saved', saved);
      case 'setting':
        if (id != 'timezone' || value == null || value['timezone'] is! String) {
          throw const FormatException('Invalid shared setting.');
        }
        final timezone = value['timezone'] as String;
        tz.getLocation(timezone);
        await store.saveSetting('timezone', timezone);
      case 'focus':
        if (id != 'active') {
          throw const FormatException('Invalid shared session slot.');
        }
        final oldValue = _decode(await store.setting('active_session'));
        final old = oldValue == null ? null : FocusSession.fromJson(oldValue);
        final next = value == null ? null : FocusSession.fromJson(value);
        if (trimUnconfirmedFocus &&
            old != null &&
            old.id != next?.id &&
            old.end.isAfter(_now)) {
          if (_now.isAfter(old.start)) {
            final stopped = old.finish(_now);
            await _history(stopped);
            await queue('session', old.id, stopped.toJson());
          } else if (await store.setting('waited_focus') != old.id) {
            // A zero-elapsed losing start is not fabricated into a positive interval.
            await store.customStatement('DELETE FROM sessions WHERE id=?', [
              old.id,
            ]);
            if (await revision('session', old.id) == 0) {
              await store.customStatement(
                "DELETE FROM sync_outbox WHERE kind='session' AND id=?",
                [old.id],
              );
            } else {
              await queue('session', old.id, null);
            }
          }
        }
        if (next == null) {
          await store.customStatement(
            "DELETE FROM settings WHERE key='active_session'",
          );
          await store.customStatement(
            "DELETE FROM settings WHERE key='paused_focus'",
          );
        } else {
          final effective = await _history(next);
          await store.saveSetting(
            'active_session',
            jsonEncode(effective.toJson()),
          );
          final pausedLeftMs = value?['paused_left_ms'];
          if (pausedLeftMs is int &&
              pausedLeftMs > 0 &&
              effective.phase == SessionPhase.focus) {
            final paused = PausedFocus(
              id: effective.rootId,
              label: effective.label,
              left: Duration(milliseconds: pausedLeftMs),
            );
            await store.saveSetting(
              'paused_focus',
              jsonEncode(paused.toJson()),
            );
          } else {
            await store.customStatement(
              "DELETE FROM settings WHERE key='paused_focus'",
            );
          }
        }
      case 'session':
        if (value == null) {
          await store.customStatement('DELETE FROM sessions WHERE id=?', [id]);
        } else {
          final next = FocusSession.fromJson(value);
          if (next.id != id) {
            throw const FormatException('Session history changed identity.');
          }
          await _history(next);
          final active = _decode(await store.setting('active_session'));
          if (active?['id'] == id &&
              next.end.isBefore(FocusSession.fromJson(active!).end)) {
            await store.saveSetting(
              'active_session',
              jsonEncode(next.toJson()),
            );
            await store.customStatement(
              "DELETE FROM settings WHERE key='paused_focus'",
            );
          }
        }
    }
  }

  Future<void> resolveConflict(
    String mutationId, {
    required bool retry,
    int? baseRevision,
  }) => store.transaction(() async {
    final rows = await conflicts();
    final conflict = rows
        .where((r) => r.change.mutationId == mutationId)
        .firstOrNull;
    if (conflict == null) return;
    if (retry) {
      final change = conflict.change;
      final value = change.kind == 'rule'
          ? await _countedFromNow(change.value)
          : change.value;
      await queue(
        change.kind,
        change.id,
        value,
        baseRevision: baseRevision ?? conflict.confirmedRevision,
      );
      await _apply(change.kind, change.id, value);
    }
    await store.customStatement(
      'DELETE FROM sync_conflicts WHERE mutation_id=?',
      [mutationId],
    );
  });

  /// A saved edit applies from now: what it adds to the rule in use counts
  /// from now too, unless it had counted earlier today.
  Future<Map<String, dynamic>?> _countedFromNow(
    Map<String, dynamic>? value,
  ) async {
    if (value == null) return null;
    final edit = ActivityRule.fromJson({...value, 'focus_block': true});
    final moments = await momentsFor(edit);
    return {
      ...value..remove('counted_from'),
      if (moments.isNotEmpty)
        'counted_from': withCountedFrom(edit, moments).toJson()['counted_from'],
    };
  }
}
