import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../core/activity.dart';

/// How long the reasons given for unlocking something are kept.
const unlocksKept = Duration(days: 8);

/// SQLite owns durable local state; no cloud connection is required to use it.
class LocalStore extends GeneratedDatabase {
  LocalStore(super.executor) : _lease = null;
  LocalStore._locked(super.executor, this._lease);
  final RandomAccessFile? _lease;
  Future<void>? _closing;
  factory LocalStore.file(File file) {
    final lease = File('${file.path}.instance').openSync(mode: FileMode.append);
    try {
      lease.lockSync(FileLock.exclusive);
    } on FileSystemException {
      lease.closeSync();
      throw StateError(
        'This data folder is already open in Grindset. Open the existing app from its system tray.',
      );
    }
    try {
      return LocalStore._locked(NativeDatabase.createInBackground(file), lease);
    } catch (_) {
      lease.closeSync();
      rethrow;
    }
  }

  @override
  Future<void> close() => _closing ??= () async {
    try {
      await super.close();
    } finally {
      await _lease?.close();
    }
  }();
  factory LocalStore.memory() => LocalStore(NativeDatabase.memory());

  @override
  int get schemaVersion => 2;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await transaction(() async {
        await customStatement(
          'CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await customStatement('''CREATE TABLE IF NOT EXISTS intervals (
        id TEXT PRIMARY KEY, device_id TEXT NOT NULL, source TEXT NOT NULL,
        start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1, CHECK (end_ms > start_ms))''');
        await customStatement(
          'CREATE INDEX IF NOT EXISTS intervals_time ON intervals(end_ms, start_ms)',
        );
        await customStatement(
          'CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await _createSharedTables();
      });
      await customStatement('PRAGMA journal_mode=WAL');
    },
    onUpgrade: (_, from, to) async {
      if (from < 2) {
        await transaction(_createSharedTables);
      }
    },
  );

  Future<void> _createSharedTables() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS sync_entities (
      kind TEXT NOT NULL, id TEXT NOT NULL, revision INTEGER NOT NULL,
      value TEXT, PRIMARY KEY(kind,id))''');
    await customStatement('''CREATE TABLE IF NOT EXISTS sync_outbox (
      kind TEXT NOT NULL, id TEXT NOT NULL, mutation_id TEXT NOT NULL UNIQUE,
      base_revision INTEGER NOT NULL, value TEXT, bootstrap INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(kind,id))''');
    await customStatement('''CREATE TABLE IF NOT EXISTS sync_conflicts (
      mutation_id TEXT PRIMARY KEY, kind TEXT NOT NULL, id TEXT NOT NULL,
      value TEXT, remote_revision INTEGER NOT NULL)''');
  }

  Future<String?> setting(String key) async {
    final row = await customSelect(
      'SELECT value FROM settings WHERE key = ?',
      variables: [Variable(key)],
    ).getSingleOrNull();
    return row?.read<String>('value');
  }

  Future<void> saveSetting(String key, String value) => customStatement(
    'INSERT INTO settings(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );

  Future<void> putUsage(UsageInterval interval, {bool pending = true}) {
    final startMs = interval.start.millisecondsSinceEpoch;
    final endMs = interval.end.millisecondsSinceEpoch;
    if (endMs <= startMs) return Future.value();
    return customStatement(
      '''
    INSERT INTO intervals(id,device_id,source,start_ms,end_ms,dirty) VALUES (?,?,?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET
      end_ms=MAX(intervals.end_ms,excluded.end_ms),
      dirty=CASE WHEN excluded.end_ms > intervals.end_ms
        THEN MAX(intervals.dirty,excluded.dirty) ELSE intervals.dirty END
    ''',
      [
        interval.id,
        interval.deviceId,
        interval.source,
        startMs,
        endMs,
        pending ? 1 : 0,
      ],
    );
  }

  Future<List<UsageInterval>> usage({
    DateTime? from,
    bool pendingOnly = false,
  }) async {
    final rows = await customSelect(
      'SELECT * FROM intervals WHERE end_ms > ? ${pendingOnly ? 'AND dirty=1' : ''} ORDER BY start_ms',
      variables: [Variable(from?.millisecondsSinceEpoch ?? 0)],
    ).get();
    return rows
        .map(
          (row) => UsageInterval(
            id: row.read<String>('id'),
            deviceId: row.read<String>('device_id'),
            source: row.read<String>('source'),
            start: DateTime.fromMillisecondsSinceEpoch(
              row.read<int>('start_ms'),
              isUtc: true,
            ),
            end: DateTime.fromMillisecondsSinceEpoch(
              row.read<int>('end_ms'),
              isUtc: true,
            ),
          ),
        )
        .toList();
  }

  // A later observation may have extended this interval while an upload ran.
  Future<void> markUploaded(UsageInterval interval) => customStatement(
    'UPDATE intervals SET dirty=0 WHERE id=? AND end_ms=?',
    [interval.id, interval.end.millisecondsSinceEpoch],
  );

  /// AI passes of this device and, once synced, of the account's others.
  /// [pendingOnly] keeps those not yet uploaded.
  Future<List<AiPass>> aiPasses({bool pendingOnly = false}) async => [
    for (final entry in await _aiPassEntries())
      if (!pendingOnly || entry['pending'] == true) AiPass.fromJson(entry),
  ];

  /// Adds or confirms [passes]; [pending] ones still need uploading. Uploaded
  /// ones are dropped 8 days behind the newest: earned time only reads today.
  Future<void> putAiPasses(
    Iterable<AiPass> passes, {
    bool pending = true,
    DateTime? now,
  }) => transaction(() async {
    if (passes.isEmpty) return;
    final entries = {
      for (final entry in await _aiPassEntries()) entry['id'] as String: entry,
      for (final pass in passes)
        pass.id: <String, dynamic>{...pass.toJson(), 'pending': pending},
    };
    final newest = entries.values
        .map((e) => AiPass.fromJson(e).end)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final ceiling = (now ?? DateTime.now()).toUtc();
    final anchor = newest.isAfter(ceiling) ? ceiling : newest;
    final oldest = anchor.subtract(const Duration(days: 8));
    await saveSetting(
      'ai_passes',
      jsonEncode([
        for (final entry in entries.values)
          if (entry['pending'] == true ||
              AiPass.fromJson(entry).end.isAfter(oldest))
            entry,
      ]),
    );
  });

  Future<List<Map<String, dynamic>>> _aiPassEntries() async => [
    for (final entry in jsonDecode(await setting('ai_passes') ?? '[]') as List)
      Map<String, dynamic>.from(entry as Map),
  ];

  /// Ended study periods of this device and, once synced, of the account's
  /// others. [pendingOnly] keeps those not yet uploaded.
  Future<List<StudyPeriod>> studyPeriods({bool pendingOnly = false}) async => [
    for (final entry in await _studyEntries())
      if (!pendingOnly || entry['pending'] == true) StudyPeriod.fromJson(entry),
  ];

  /// Adds or confirms [periods]; [pending] ones still need uploading.
  /// Uploaded ones are dropped 8 days behind the newest, like AI passes.
  Future<void> putStudyPeriods(
    Iterable<StudyPeriod> periods, {
    bool pending = true,
    DateTime? now,
  }) => transaction(() async {
    final removed = await removedStudyPeriods();
    periods = periods.where((p) => !removed.contains(p.id));
    if (periods.isEmpty) return;
    final entries = {
      for (final entry in await _studyEntries()) entry['id'] as String: entry,
    };
    for (final period in periods) {
      final stored = entries[period.id];
      // A running period saved meanwhile keeps its later end, still pending.
      if (stored != null &&
          StudyPeriod.fromJson(stored).end.isAfter(period.end)) {
        continue;
      }
      entries[period.id] = {...period.toJson(), 'pending': pending};
    }
    final newest = entries.values
        .map((e) => StudyPeriod.fromJson(e).end)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final ceiling = (now ?? DateTime.now()).toUtc();
    final anchor = newest.isAfter(ceiling) ? ceiling : newest;
    final oldest = anchor.subtract(const Duration(days: 8));
    await saveSetting(
      'study_periods',
      jsonEncode([
        for (final entry in entries.values)
          if (entry['pending'] == true ||
              StudyPeriod.fromJson(entry).end.isAfter(oldest))
            entry,
      ]),
    );
  });

  /// Removes the periods [ids] here and keeps their ids until the account
  /// has removed them too, so no upload or download brings them back.
  Future<void> deleteStudyPeriods(Iterable<String> ids) =>
      transaction(() async {
        final drop = ids.toSet();
        if (drop.isEmpty) return;
        await saveSetting(
          'study_periods',
          jsonEncode([
            for (final entry in await _studyEntries())
              if (!drop.contains(entry['id'])) entry,
          ]),
        );
        await _saveRemovedStudy({...await removedStudyPeriods(), ...drop});
      });

  /// Ids of periods removed here that the account may still have.
  Future<Set<String>> removedStudyPeriods() async => {
    for (final id
        in jsonDecode(await setting('study_removed') ?? '[]') as List)
      id as String,
  };

  /// The account no longer has the periods [ids].
  Future<void> confirmStudyRemoved(Iterable<String> ids) =>
      transaction(() async {
        await _saveRemovedStudy(
          (await removedStudyPeriods()).difference(ids.toSet()),
        );
      });

  Future<void> _saveRemovedStudy(Set<String> ids) =>
      saveSetting('study_removed', jsonEncode(ids.toList()));

  /// Drops synced periods ending after [since] that the account no longer
  /// has: [remote] is every id it has for that time. Pending ones and those
  /// kept on this device only stay.
  Future<void> keepRemoteStudyPeriods(Set<String> remote, DateTime since) =>
      transaction(() async {
        final entries = await _studyEntries();
        final kept = [
          for (final entry in entries)
            if (entry['pending'] == true ||
                remote.contains(entry['id']) ||
                !syncableSource(entry['source'] as String) ||
                !StudyPeriod.fromJson(entry).end.isAfter(since))
              entry,
        ];
        if (kept.length != entries.length) {
          await saveSetting('study_periods', jsonEncode(kept));
        }
      });

  Future<List<Map<String, dynamic>>> _studyEntries() async => [
    for (final entry
        in jsonDecode(await setting('study_periods') ?? '[]') as List)
      Map<String, dynamic>.from(entry as Map),
  ];

  Future<List<ActivityRule>> rules() async {
    final value = await setting('rules');
    if (value == null) return [];
    return (jsonDecode(value) as List)
        .map((r) => ActivityRule.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<void> saveRules(Iterable<ActivityRule> rules) =>
      saveSetting('rules', jsonEncode(rules.map((r) => r.toJson()).toList()));

  /// Call only after collectors, browser requests and cloud sync are drained.
  Future<void> clearLocalData() async {
    await customStatement('PRAGMA secure_delete=ON');
    await transaction(() async {
      for (final table in [
        'sync_conflicts',
        'sync_outbox',
        'sync_entities',
        'sessions',
        'intervals',
        'settings',
      ]) {
        await customStatement('DELETE FROM $table');
      }
    });
    await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    await customStatement('VACUUM');
    await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  /// Snapshot quickly, then stream the archive off-thread without holding the
  /// live journal open for a slow file picker or destination drive.
  Future<void> exportTo(
    File destination, {
    required DateTime exportedAt,
  }) async {
    if (await destination.exists()) {
      throw FileSystemException(
        'Export destination already exists.',
        destination.path,
      );
    }
    final directory = await Directory.systemTemp.createTemp('grindset-snapshot-');
    try {
      final snapshot = File('${directory.path}/snapshot.sqlite');
      await customStatement('VACUUM INTO ?', [snapshot.path]);
      await _exportInBackground((
        snapshot: snapshot.path,
        destination: destination.path,
        exportedAt: exportedAt.toUtc().toIso8601String(),
        schema: schemaVersion,
      ));
    } finally {
      await directory.delete(recursive: true);
    }
  }
}

/// The reasons in [log] still kept [at] then. They are only dropped from
/// storage when Grindset starts or logs another.
String _withoutOldUnlocks(String log, DateTime at) {
  try {
    return jsonEncode([
      for (final entry in jsonDecode(log) as List)
        if (DateTime.tryParse('${(entry as Map)['at']}') case final given
            when given == null || at.difference(given) < unlocksKept)
          entry,
    ]);
  } on Object {
    return log;
  }
}

Future<void> _exportInBackground(
  ({String snapshot, String destination, String exportedAt, int schema}) data,
) => Isolate.run(() => _writeArchive(data));

void _writeArchive(
  ({String snapshot, String destination, String exportedAt, int schema}) data,
) {
  final database = sql.sqlite3.open(data.snapshot, mode: sql.OpenMode.readOnly);
  RandomAccessFile? output;
  try {
    output = File(data.destination).openSync(mode: FileMode.writeOnly);
    const publicSettings = {
      'device_id',
      'device_name',
      'cloud_owner',
      'timezone',
      'rules',
      'ai_passes',
      'study_periods',
      'focus_flags',
      'focus_profiles',
      'active_focus_profile',
      'active_session',
      'preset_focus',
      'preset_rest',
      'overrides',
      'paused_focus',
      'focus_hours',
      'focus_hours_saved',
      'focus_hours_events',
      'focus_hours_skips',
      'strict_mode',
      'earned_time',
      'unlock_pause',
      'unlock_log',
      'unlock_passes',
      'break_until',
      'active_study',
      'theme',
      'tracking_enabled',
      'completion_alerts_enabled',
      'budget_warnings_enabled',
      'block_warnings_enabled',
      'session_breaks_enabled',
      'breathing_enabled',
      'android_imported_until',
      'tracking_interruption',
    };
    final settings = <String, String>{};
    for (final row in database.select(
      'SELECT key,value FROM settings ORDER BY key',
    )) {
      if (publicSettings.contains(row['key'])) {
        settings[row['key'] as String] = row['value'] as String;
      }
    }
    if (settings['unlock_log'] case final log?) {
      settings['unlock_log'] = _withoutOldUnlocks(
        log,
        DateTime.parse(data.exportedAt),
      );
    }
    final header = jsonEncode({
      'format': 'grindset-export',
      'version': 1,
      'schema_version': data.schema,
      'exported_at': data.exportedAt,
      'settings': settings,
    });
    output.writeStringSync(header.substring(0, header.length - 1));
    for (final table in [
      'intervals',
      'sessions',
      'sync_entities',
      'sync_outbox',
      'sync_conflicts',
    ]) {
      output.writeStringSync(',\n"$table":[');
      int? cursor;
      var first = true;
      while (true) {
        final rows = database.select(
          'SELECT rowid AS export_cursor,* FROM $table ${cursor == null ? '' : 'WHERE rowid > ?'} ORDER BY rowid LIMIT 500',
          cursor == null ? [] : [cursor],
        );
        if (rows.isEmpty) break;
        final batch = <String>[];
        for (final row in rows) {
          cursor = row['export_cursor'] as int;
          final record = Map<String, dynamic>.from(row)
            ..remove('export_cursor');
          batch.add(jsonEncode(record));
        }
        output.writeStringSync('${first ? '' : ','}${batch.join(',\n')}');
        first = false;
      }
      output.writeStringSync(']');
    }
    output.writeStringSync('\n}\n');
    output.flushSync();
  } finally {
    try {
      output?.closeSync();
    } finally {
      database.close();
    }
  }
}
