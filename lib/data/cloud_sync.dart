import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/timezone.dart' as tz;

import '../app_controller.dart' show UnlockJudge;
import '../core/activity.dart';
import '../core/earned_balance.dart';
import 'local_store.dart';
import 'shared_state.dart';

/// Confirmed usage is retryable and idempotent; offline intervals are never guessed.
/// The AI unlock check could not give an answer. Its message is for people.
class UnlockCheckFailed implements Exception {
  const UnlockCheckFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

class CloudSync extends ChangeNotifier {
  CloudSync({
    required this.client,
    required this.store,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final SupabaseClient client;
  final LocalStore store;
  final DateTime Function() _clock;
  DateTime get _now => _clock().toUtc();
  late final _shared = SharedState(store, clock: _clock);
  List<SharedConflict> conflicts = [];
  String? notice;
  static const _requestTimeout = Duration(seconds: 20);
  Future<void>? _inFlight;
  Future<void>? _reloading;

  /// AI passes and study periods of past days rarely change: the last 7 days
  /// are fetched on the first sync and hourly after; today every sync.
  DateTime? _weekFetchedAt;
  static const _weekRefresh = Duration(hours: 1);

  /// Uploads can commit out of order, so a row may appear on the server a
  /// little after the time it was stamped with.
  static const _usageOverlap = Duration(minutes: 2);
  Timer? _timer;
  StreamSubscription<AuthState>? _auth;
  bool _busy = false;
  bool _disposed = false;
  bool _automaticRunning = false;
  bool _pendingReload = false;
  bool _queued = false;
  VoidCallback? _wake;

  void requestSync() {
    if (_disposed) return;
    _queued = true;
    if (!_busy && !_automaticRunning) _wake?.call();
  }

  int _generation = 0;
  int _failures = 0;
  List<Map<String, dynamic>> devices = [];
  DateTime? lastSync;
  String? lastError;
  bool get syncing => _busy;

  /// How far a start may be ahead of the server's clock before the server
  /// refuses it.
  static const _allowedAhead = Duration(minutes: 5);
  Duration? _clockAhead;

  /// The longest interval and interval id the server takes. A longer interval
  /// goes up cut short, as refusing one would refuse its whole batch.
  static const _maxUsage = Duration(hours: 25);
  static const _maxUsageId = 200;

  /// How far this device's clock was ahead of the server at the last sync,
  /// when that is too far for new sessions to be accepted.
  Duration? get clockAhead => signedIn ? _clockAhead : null;

  Future<void> startAutomatic({
    required String deviceId,
    required String platform,
    required DateTime Function() since,
    required Future<void> Function() onDownloaded,
    Duration interval = const Duration(seconds: 30),
  }) async {
    if (_disposed) throw StateError('Cloud sync is closed.');
    if (interval <= Duration.zero) {
      throw ArgumentError('Choose a positive sync interval.');
    }
    _timer?.cancel();
    await _auth?.cancel();
    final generation = ++_generation;
    final owner = await store.setting('cloud_owner');
    lastSync = owner == client.auth.currentUser?.id
        ? DateTime.tryParse(await store.setting('last_usage_sync') ?? '')
        : null;
    var visibleUser = client.auth.currentUser?.id;
    void schedule(Duration delay) {
      if (_disposed || generation != _generation) return;
      _timer?.cancel();
      _timer = Timer(delay, () async {
        if (_disposed || generation != _generation) return;
        if (_automaticRunning || _busy) {
          schedule(interval);
          return;
        }
        _automaticRunning = true;
        _queued = false;
        try {
          if (client.auth.currentUser != null) {
            await synchronize(
              deviceId: deviceId,
              platform: platform,
              since: since(),
            );
            _failures = 0;
          }
        } catch (error) {
          _failures = math.min(_failures + 1, 4);
          lastError = error.toString();
          _changed();
        } finally {
          if (_pendingReload && !_disposed) {
            _pendingReload = false;
            late final Future<void> reload;
            reload = onDownloaded().whenComplete(() {
              if (identical(_reloading, reload)) _reloading = null;
            });
            _reloading = reload;
            try {
              await reload;
            } catch (error) {
              lastError = error.toString();
              _changed();
            }
          }
          _automaticRunning = false;
          schedule(
            _queued
                ? Duration.zero
                : Duration(
                    milliseconds: math.min(
                      300000,
                      interval.inMilliseconds * (1 << _failures),
                    ),
                  ),
          );
        }
      });
    }

    _wake = () => schedule(Duration.zero);
    _auth = client.auth.onAuthStateChange.listen((event) {
      final user = event.session?.user.id;
      if (visibleUser != user) {
        visibleUser = user;
        if (user != null) removed = accountDeleted = false;
        devices = [];
        _weekFetchedAt = null;
        conflicts = [];
        notice = null;
        lastSync = null;
        lastError = null;
        _changed();
      }
      schedule(Duration.zero);
    });
    schedule(Duration.zero);
  }

  Future<void> synchronize({
    required String deviceId,
    required String platform,
    required DateTime since,
  }) {
    if (_disposed) return Future.error(StateError('Cloud sync is closed.'));
    final pending = _inFlight;
    if (pending != null) return pending;
    late final Future<void> operation;
    operation =
        _synchronize(
          deviceId: deviceId,
          platform: platform,
          since: since,
        ).whenComplete(() {
          if (identical(_inFlight, operation)) _inFlight = null;
          if (_queued && !_automaticRunning && !_disposed) _wake?.call();
        });
    _inFlight = operation;
    return operation;
  }

  void _checkActive(String owner) {
    if (_disposed || client.auth.currentUser?.id != owner) {
      throw StateError(
        'Sync stopped because the account or app lifetime changed.',
      );
    }
  }

  Future<void> _synchronize({
    required String deviceId,
    required String platform,
    required DateTime since,
  }) async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Sign in before syncing.');
    _busy = true;
    lastError = null;
    _changed();
    try {
      final owner = await store.setting('cloud_owner');
      if (owner != null && owner != user.id) {
        throw StateError(
          'This local database belongs to a different account. Do not upload it to another user.',
        );
      }
      _checkActive(user.id);
      await store.saveSetting('cloud_owner', user.id);
      // Taken before the request, so a slow answer never looks like a fast
      // clock.
      final askedAt = _now;
      final savedName = (await store.setting('device_name'))?.trim();
      final defaultLabel = '$platform device';
      final initialLabel = savedName != null && savedName.isNotEmpty
          ? savedName
          : defaultLabel;
      final List<Map<String, dynamic>> registered;
      try {
        registered = await client
            .from('devices')
            .upsert({
              'user_id': user.id,
              'id': deviceId,
              'label': initialLabel,
              'platform': platform,
            }, onConflict: 'user_id,id')
            .select()
            .timeout(_requestTimeout);
      } on PostgrestException catch (error) {
        if (error.code != '42501') rethrow;
        _checkActive(user.id);
        final own = await client
            .from('devices')
            .select()
            .eq('user_id', user.id)
            .eq('id', deviceId)
            .timeout(_requestTimeout);
        _checkActive(user.id);
        if (own.any((row) => row['revoked_at'] != null)) {
          await _removedHere();
          return;
        }
        if (await _sessionEnded()) return;
        rethrow;
      }
      _checkActive(user.id);
      if (registered.any(
        (row) => row['id'] == deviceId && row['revoked_at'] != null,
      )) {
        await _removedHere();
        return;
      }
      final namePending = await store.setting('device_name_pending') == 'true';
      if (namePending && savedName != null && savedName.isNotEmpty) {
        await client
            .rpc(
              'rename_device',
              params: {'p_device_id': deviceId, 'p_label': savedName},
            )
            .timeout(_requestTimeout);
        _checkActive(user.id);
        await store.transaction(() async {
          if ((await store.setting('device_name'))?.trim() == savedName) {
            await store.saveSetting('device_name_pending', 'false');
          }
        });
      }
      final serverTime = registered
          .where((row) => row['id'] == deviceId)
          .firstOrNull?['last_seen_at'];
      final serverNow = serverTime is String
          ? DateTime.tryParse(serverTime)?.toUtc()
          : null;
      final ahead = serverNow == null ? null : askedAt.difference(serverNow);
      _clockAhead = ahead != null && ahead > _allowedAhead ? ahead : null;
      final latestStart = serverNow?.add(_allowedAhead);
      await _synchronizeShared(user.id, deviceId, serverNow, latestStart);
      _pendingReload = true;
      await _synchronizeEarnedTime(user.id, deviceId);
      _pendingReload = true;
      final zone = tz.getLocation(await store.setting('timezone') ?? 'UTC');
      final canonicalDay = accountDay(_now, zone).$1;
      final fetchWeek =
          _weekFetchedAt == null ||
          _now.difference(_weekFetchedAt!) >= _weekRefresh;
      final today = canonicalDay.isBefore(since) ? canonicalDay : since;
      final exemptSince = fetchWeek
          ? today.subtract(const Duration(days: 7))
          : today;
      final pending = <UsageInterval>[];
      for (final interval in await store.usage(pendingOnly: true)) {
        if (_startsAfter(interval.end, latestStart)) continue;
        if (syncableSource(interval.source) &&
            interval.id.length <= _maxUsageId) {
          pending.add(interval);
        } else {
          // The server would refuse the whole batch over it; keep it here.
          await store.markUploaded(interval);
        }
      }
      // Passes go up before the usage they cover, and are read after the usage
      // here, so a device that sees that usage has its pass in the same sync.
      await _uploadPasses(user.id, latestStart);
      await _removeStudy(user.id);
      await _uploadStudy(user.id, latestStart);
      for (var start = 0; start < pending.length; start += 100) {
        _checkActive(user.id);
        final batch = pending.skip(start).take(100).toList();
        await client
            .from('usage_intervals')
            .upsert(
              [
                for (final i in batch)
                  {
                    ...i.toJson(),
                    if (i.end.difference(i.start) > _maxUsage)
                      'ended_at': i.start.add(_maxUsage).toIso8601String(),
                    'user_id': user.id,
                  },
              ],
              onConflict: 'user_id,id',
            )
            .timeout(_requestTimeout);
        _checkActive(user.id);
        for (final interval in batch) {
          await store.markUploaded(interval);
        }
      }
      final changedAfter = DateTime.tryParse(
        await store.setting('usage_cursor') ?? '',
      )?.toUtc().subtract(_usageOverlap);
      if (changedAfter == null) {
        // A fast device clock must not cut the only full download short.
        final serverDay = serverNow == null
            ? today
            : accountDay(serverNow, zone).$1;
        await _downloadWeek(
          user.id,
          (serverDay.isBefore(today) ? serverDay : today).subtract(
            const Duration(days: 7),
          ),
        );
      } else {
        await _downloadChangedUsage(user.id, deviceId, changedAfter);
      }
      await _downloadPasses(user.id, exemptSince);
      await _downloadStudy(user.id, exemptSince);
      _pendingReload = true;
      // A rename made while the devices are on their way is newer than they
      // are, also when it was confirmed meanwhile.
      final nameBefore = await store.setting('device_name');
      final renaming = await store.setting('device_name_pending') == 'true';
      final confirmedDevices = await client
          .from('devices')
          .select()
          .eq('user_id', user.id)
          .order('label')
          .timeout(_requestTimeout);
      _checkActive(user.id);
      final completed = _now;
      if (fetchWeek) _weekFetchedAt = completed;
      if (serverNow != null) {
        await store.saveSetting('usage_cursor', serverNow.toIso8601String());
      }
      await store.saveSetting('last_usage_sync', completed.toIso8601String());
      devices = [
        for (final device in confirmedDevices)
          if (device['revoked_at'] == null) device,
      ];
      final ownDevice = devices
          .where((d) => d['id'] == deviceId)
          .firstOrNull;
      final serverLabel = (ownDevice?['label'] as String?)?.trim();
      if (serverLabel != null &&
          serverLabel.isNotEmpty &&
          !renaming) {
        await store.transaction(() async {
          final saved = await store.setting('device_name');
          if (saved != nameBefore ||
              await store.setting('device_name_pending') == 'true') {
            return;
          }
          final localName = saved?.trim();
          final desired = serverLabel == defaultLabel &&
                  (localName == null || localName.isEmpty)
              ? null
              : serverLabel;
          if (desired != null && desired != localName) {
            await store.saveSetting('device_name', desired);
            _pendingReload = true;
          }
        });
      }
      lastSync = completed;
    } catch (error) {
      lastError = error.toString();
      rethrow;
    } finally {
      _busy = false;
      _changed();
    }
  }

  Future<void> _downloadWeek(String owner, DateTime since) async {
    // Supabase's row limit is not a day boundary. Fetch every confirmed page.
    for (var offset = 0; ; offset += 500) {
      _checkActive(owner);
      final rows = await client
          .from('usage_intervals')
          .select()
          .eq('user_id', owner)
          .gt('ended_at', since.toIso8601String())
          .order('id')
          .range(offset, offset + 499)
          .timeout(_requestTimeout);
      await _storeUsage(owner, rows);
      if (rows.length < 500) break;
    }
  }

  /// Pages by key: a row that changes meanwhile moves to the end, and an
  /// offset would then skip another one.
  Future<void> _downloadChangedUsage(
    String owner,
    String deviceId,
    DateTime after,
  ) async {
    Map<String, dynamic>? last;
    while (true) {
      _checkActive(owner);
      final changed = client
          .from('usage_intervals')
          .select()
          .eq('user_id', owner)
          .neq('device_id', deviceId);
      final rows =
          await (last == null
                  ? changed.gt('updated_at', after.toIso8601String())
                  : changed
                        .gte('updated_at', last['updated_at'] as String)
                        .or(
                          'updated_at.gt.${_quoted(last['updated_at'])},'
                          'id.gt.${_quoted(last['id'])}',
                        ))
              .order('updated_at', ascending: true)
              .order('id', ascending: true)
              .limit(500)
              .timeout(_requestTimeout);
      await _storeUsage(owner, rows);
      if (rows.length < 500) break;
      last = rows.last;
    }
  }

  static String _quoted(Object? value) =>
      '"${'$value'.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  Future<void> _storeUsage(
    String owner,
    List<Map<String, dynamic>> rows,
  ) async {
    _checkActive(owner);
    await store.transaction(() async {
      for (final row in rows) {
        await store.putUsage(UsageInterval.fromJson(row), pending: false);
      }
    });
    _pendingReload = true;
  }

  /// Set when another device removed this one from the account.
  bool removed = false;

  /// Set when the account was deleted elsewhere.
  bool accountDeleted = false;

  Future<void> _removedHere() {
    removed = true;
    return _signOutHere();
  }

  /// Signs out here when the account was deleted, or this sign-in ended
  /// elsewhere. Until its token runs out, the server only refuses the sync.
  Future<bool> _sessionEnded() async {
    try {
      await client.auth.getUser().timeout(_requestTimeout);
      return false;
    } on AuthException catch (error) {
      if (error.code == 'user_not_found') {
        accountDeleted = true;
      } else if (error.code != 'session_not_found') {
        return false;
      }
    } on Object {
      return false;
    }
    await _signOutHere();
    return true;
  }

  Future<void> _signOutHere() async {
    devices = [];
    try {
      await client.auth
          .signOut(scope: SignOutScope.local)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Local sign-out clears in-memory state first; never hang shutdown.
    }
  }

  /// Renames this or another active device on the account.
  Future<void> renameDevice(String deviceId, String label) async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Sign in before renaming a device.');
    final trimmed = label.trim();
    if (trimmed.isEmpty || trimmed.length > 120) {
      throw ArgumentError('Choose a device name between 1 and 120 characters.');
    }
    await client
        .rpc(
          'rename_device',
          params: {'p_device_id': deviceId, 'p_label': trimmed},
        )
        .timeout(_requestTimeout);
    _checkActive(user.id);
    devices = [
      for (final device in devices)
        device['id'] == deviceId ? {...device, 'label': trimmed} : device,
    ];
    _changed();
  }

  /// Removes another device from the account: it is signed out and can no
  /// longer sync. What it already recorded stays.
  Future<void> revokeDevice(String deviceId) async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Sign in before removing a device.');
    await client
        .rpc('revoke_device', params: {'p_device_id': deviceId})
        .timeout(_requestTimeout);
    _checkActive(user.id);
    devices = [
      for (final device in devices)
        if (device['id'] != deviceId) device,
    ];
    _changed();
  }

  /// What [_synchronizeEarnedTime] saw when the account had no row yet: a time
  /// before any row's.
  static const _noEarnedTime = '-infinity';

  /// Whether another device ever joined the account. A device that leaves keeps
  /// its row, so this also finds the one that set up the account.
  Future<bool> _joinedElsewhere(String owner, String deviceId) async {
    final others = await client
        .from('devices')
        .select('id')
        .eq('user_id', owner)
        .neq('id', deviceId)
        .limit(1)
        .timeout(_requestTimeout);
    _checkActive(owner);
    return others.isNotEmpty;
  }

  static bool _sameMoment(Object? a, Object? b) =>
      a is String &&
      b is String &&
      (a == b ||
          (DateTime.tryParse(a)?.isAtSameMomentAs(
                DateTime.tryParse(b) ?? DateTime(0),
              ) ??
              false));

  /// Sends a change made here, then takes the account's setting. Before
  /// this device first syncs it, a choice made here loses to the account's,
  /// also to the default of an account that never saved one. Later, it loses
  /// when the account's changed since this device last saw it.
  Future<void> _synchronizeEarnedTime(String owner, String deviceId) async {
    _checkActive(owner);
    final rows = await client
        .from('earned_time')
        .select()
        .eq('user_id', owner)
        .timeout(_requestTimeout);
    _checkActive(owner);
    final joined = await store.setting('earned_time_synced') == 'true';
    final pending = await store.setting('earned_time_pending') == 'true';
    final local = await store.setting('earned_time');
    final edited = pending && local != null;
    Map<String, dynamic>? confirmed = rows.firstOrNull;
    final takesDefault =
        edited &&
        !joined &&
        confirmed == null &&
        await _joinedElsewhere(owner, deviceId);
    final upload =
        edited &&
        !takesDefault &&
        (confirmed == null ||
            (joined &&
                _sameMoment(
                  confirmed['updated_at'],
                  await store.setting('earned_time_seen'),
                )));
    var accepted = false;
    if (upload) {
      final value = decodeEarnedTime(local);
      // The server starts a new row that is on now. Without a row the whole
      // day counted, which it keeps when asked to.
      final keepsDay =
          joined && rows.isEmpty && value.enabled && value.enabledAt == null;
      final saved = await client
          .rpc(
            'save_earned_time',
            params: {
              'p_enabled': value.enabled,
              'p_focus_minutes': value.focusMinutes,
              'p_keep_day': keepsDay,
              'p_expected_updated_at':
                  confirmed?['updated_at'] ?? _noEarnedTime,
            },
          )
          .timeout(_requestTimeout);
      _checkActive(owner);
      confirmed = Map<String, dynamic>.from(saved as Map);
      // Another device's change that came first is returned instead.
      accepted =
          confirmed['enabled'] == value.enabled &&
          confirmed['focus_minutes'] == value.focusMinutes;
    }
    final updatedAt = confirmed?['updated_at'];
    final seen = updatedAt is String ? updatedAt : _noEarnedTime;
    // A change made here meanwhile stays pending for the next sync.
    await store.transaction(() async {
      if (await store.setting('earned_time') != local) {
        if (accepted) {
          await store.saveSetting('earned_time_seen', seen);
          await store.saveSetting('earned_time_synced', 'true');
        }
        return;
      }
      final row = confirmed;
      if (row != null &&
          row['enabled'] is bool &&
          row['focus_minutes'] is int) {
        final enabledAt = row['enabled_at'];
        if (row['enabled'] == false) {
          final off = _turnedOff(row, joined ? decodeEarnedTime(local) : null);
          if (off != null) {
            await store.saveSetting(
              'earned_time_off',
              encodeEarnedTimeOff(off),
            );
          }
        }
        await store.saveSetting(
          'earned_time',
          encodeEarnedTime((
            enabled: row['enabled'] as bool,
            focusMinutes: row['focus_minutes'] as int,
            enabledAt: enabledAt is String
                ? DateTime.tryParse(enabledAt)?.toUtc()
                : null,
          )),
        );
      } else if (takesDefault) {
        await store.saveSetting(
          'earned_time',
          encodeEarnedTime(defaultEarnedTime),
        );
      }
      await store.saveSetting('earned_time_seen', seen);
      await store.saveSetting('earned_time_pending', 'false');
      await store.saveSetting('earned_time_synced', 'true');
    });
  }

  /// What to remember of a [row] that is off: what the server kept or, when
  /// it kept nothing, the start this device had until now.
  EarnedTimeOff? _turnedOff(Map<String, dynamic> row, EarnedTime? local) =>
      decodeEarnedTimeOff(
        jsonEncode({'from': row['kept_start'], 'until': row['turned_off_at']}),
      ) ??
      (local != null && local.enabled
          ? (from: local.enabledAt, until: _now)
          : null);

  static bool _startsAfter(DateTime? start, DateTime? latest) =>
      start != null && latest != null && start.isAfter(latest);

  Future<void> _uploadPasses(String owner, DateTime? latestStart) async {
    final pending = <AiPass>[];
    final local = <AiPass>[];
    for (final pass in await store.aiPasses(pendingOnly: true)) {
      if (_startsAfter(pass.start, latestStart)) continue;
      (syncableSource(pass.source) ? pending : local).add(pass);
    }
    await store.putAiPasses(local, pending: false);
    for (var start = 0; start < pending.length; start += 100) {
      _checkActive(owner);
      final batch = pending.skip(start).take(100).toList();
      try {
        await _upsertPasses(owner, batch);
      } on PostgrestException catch (error) {
        if (error.code != '42501') rethrow;
        // One refused pass fails the batch; the server keeps none of it.
        for (final pass in batch) {
          _checkActive(owner);
          try {
            await _upsertPasses(owner, [pass]);
          } on PostgrestException catch (error) {
            if (error.code != '42501') rethrow;
          }
          _checkActive(owner);
          // A refused pass stays on this device and is not retried.
          await store.putAiPasses([pass], pending: false);
        }
        continue;
      }
      _checkActive(owner);
      await store.putAiPasses(batch, pending: false);
    }
  }

  // A pass never changes, so a retried upload keeps the stored one.
  Future<void> _upsertPasses(String owner, List<AiPass> passes) => client
      .from('ai_passes')
      .upsert(
        passes.map((p) => {...p.toJson(), 'user_id': owner}).toList(),
        onConflict: 'user_id,id',
        ignoreDuplicates: true,
      )
      .timeout(_requestTimeout);

  Future<void> _downloadPasses(String owner, DateTime since) async {
    for (var offset = 0; ; offset += 500) {
      _checkActive(owner);
      final rows = await client
          .from('ai_passes')
          .select()
          .eq('user_id', owner)
          .gt('ended_at', since.toIso8601String())
          .order('id')
          .range(offset, offset + 499)
          .timeout(_requestTimeout);
      _checkActive(owner);
      await store.putAiPasses(rows.map(AiPass.fromJson), pending: false);
      if (rows.length < 500) break;
    }
  }

  Future<void> _uploadStudy(String owner, DateTime? latestStart) async {
    final pending = <StudyPeriod>[];
    final local = <StudyPeriod>[];
    for (final period in await store.studyPeriods(pendingOnly: true)) {
      if (_startsAfter(period.start, latestStart)) continue;
      (syncableSource(period.source) ? pending : local).add(period);
    }
    await store.putStudyPeriods(local, pending: false);
    for (var start = 0; start < pending.length; start += 100) {
      _checkActive(owner);
      final batch = pending.skip(start).take(100).toList();
      await client
          .from('study_periods')
          .upsert(
            batch.map((p) => {...p.toJson(), 'user_id': owner}).toList(),
            onConflict: 'user_id,id',
          )
          .timeout(_requestTimeout);
      _checkActive(owner);
      await store.putStudyPeriods(batch, pending: false);
    }
  }

  /// Periods undone here leave the account; other devices drop them when
  /// their next download no longer finds them.
  Future<void> _removeStudy(String owner) async {
    final removed = (await store.removedStudyPeriods()).toList();
    for (var start = 0; start < removed.length; start += 100) {
      _checkActive(owner);
      final batch = removed.skip(start).take(100).toList();
      await client
          .from('study_periods')
          .delete()
          .eq('user_id', owner)
          .inFilter('id', batch)
          .timeout(_requestTimeout);
      _checkActive(owner);
      await store.confirmStudyRemoved(batch);
    }
  }

  Future<void> _downloadStudy(String owner, DateTime since) async {
    final remote = <String>{};
    for (var offset = 0; ; offset += 500) {
      _checkActive(owner);
      final rows = await client
          .from('study_periods')
          .select()
          .eq('user_id', owner)
          .gt('ended_at', since.toIso8601String())
          .order('id')
          .range(offset, offset + 499)
          .timeout(_requestTimeout);
      _checkActive(owner);
      final periods = rows.map(StudyPeriod.fromJson).toList();
      remote.addAll(periods.map((p) => p.id));
      await store.putStudyPeriods(periods, pending: false);
      if (rows.length < 500) break;
    }
    await store.keepRemoteStudyPeriods(remote, since);
  }

  Future<void> _synchronizeShared(
    String owner,
    String deviceId,
    DateTime? serverNow,
    DateTime? latestStart,
  ) async {
    // Only a device joining with rules of its own has anything to compare.
    await _shared.seed(
      accountRules: await _shared.seeded() || (await store.rules()).isEmpty
          ? const []
          : await _accountRules(owner),
    );
    if (serverNow != null) await _shared.settleMoments(serverNow: serverNow);
    Future<void> upload(List<SharedChange> changes) async {
      if (changes.isEmpty) return;
      _checkActive(owner);
      final response = await client
          .rpc(
            'apply_shared_changes',
            params: {
              'p_device_id': deviceId,
              'p_expected_owner': owner,
              'p_changes': changes.map((c) => c.toJson()).toList(),
            },
          )
          .timeout(_requestTimeout);
      _checkActive(owner);
      if (response is! List || response.length != changes.length) {
        throw const FormatException(
          'Shared sync returned incomplete acknowledgements.',
        );
      }
      final byId = {for (final change in changes) change.mutationId: change};
      final seen = <String>{};
      await store.transaction(() async {
        for (final item in response) {
          final result = Map<String, dynamic>.from(item as Map);
          final id = result['mutation_id'];
          final change = byId[id];
          if (change == null ||
              !seen.add(id as String) ||
              result['applied'] is! bool) {
            throw const FormatException('Invalid shared sync acknowledgement.');
          }
          await _shared.accept(
            change,
            applied: result['applied'] as bool,
            record: Map<String, dynamic>.from(result['record'] as Map),
          );
        }
      });
    }

    // Reconcile the shared slot before capturing history uploads. Losing local
    // sessions are trimmed at the actual reconciliation time, not their deadline.
    final fast = await _shared.startedOnFastClock(ahead: _clockAhead != null);
    final focusEnd = await _shared.unsentFocusEnd(
      serverNow: fast ? serverNow : null,
    );
    if (focusEnd != null) await upload([focusEnd]);
    final focus = await _shared.pending(focusOnly: true);
    final next = focus.firstOrNull;
    String? heldBack;
    if (next != null &&
        (_startsAfter(next.start, latestStart) ||
            (fast &&
                serverNow != null &&
                await _shared.waitsForLastEnd(next, serverNow)))) {
      await _shared.rememberWaitingFocus(next);
      heldBack = next.value?['id'] as String?;
    } else {
      await upload(focus);
    }
    final pending = [
      for (final change in await _shared.pending(excludeFocus: true))
        // The history of a session that waits would show on other devices
        // before the session itself, and stay there if it loses.
        if (!_startsAfter(change.start, latestStart) &&
            !(change.kind == 'session' && change.id == heldBack))
          change,
    ];
    for (var offset = 0; offset < pending.length; offset += 100) {
      await upload(pending.skip(offset).take(100).toList());
    }
    var cursor = int.tryParse(await store.setting('shared_cursor') ?? '') ?? 0;
    while (true) {
      _checkActive(owner);
      final rows = await client
          .from('shared_state')
          .select('kind,id,revision,value')
          .eq('user_id', owner)
          .gt('revision', cursor)
          .order('revision', ascending: true)
          .limit(500)
          .timeout(_requestTimeout);
      _checkActive(owner);
      await store.transaction(() async {
        for (final row in rows) {
          final revision = row['revision'] as int;
          if (revision <= cursor) {
            throw const FormatException(
              'Shared sync revisions are not ordered.',
            );
          }
          await _shared.receive(row);
          cursor = revision;
        }
        await store.saveSetting('shared_cursor', '$cursor');
      });
      if (rows.length < 500) break;
    }
    conflicts = await _shared.conflicts();
    notice = await store.setting('shared_notice');
  }

  /// The sources of the account's rules, read before this device joins.
  Future<List<List<String>>> _accountRules(String owner) async {
    _checkActive(owner);
    final rows = await client
        .from('shared_state')
        .select('kind,id,revision,value')
        .eq('user_id', owner)
        .eq('kind', 'rule')
        .gt('revision', 0)
        .order('revision', ascending: true)
        .limit(1000)
        .timeout(_requestTimeout);
    _checkActive(owner);
    return [
      for (final row in rows)
        if (row['kind'] == 'rule' && row['value'] is Map)
          [
            for (final source
                in (row['value'] as Map)['sources'] as List? ?? [])
              '$source',
          ],
    ];
  }

  Future<void> resolveConflict(
    String mutationId, {
    required bool retry,
    int? baseRevision,
  }) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null || owner != await store.setting('cloud_owner')) {
      throw StateError('Sign in to the owner account before resolving edits.');
    }
    _checkActive(owner);
    await _shared.resolveConflict(
      mutationId,
      retry: retry,
      baseRevision: baseRevision,
    );
    conflicts = await _shared.conflicts();
    _changed();
  }

  Future<void> dismissNotice() async {
    await store.saveSetting('shared_notice', '');
    notice = null;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool get signedIn => client.auth.currentUser != null;

  UnlockJudge? get aiCheck => signedIn ? checkUnlock : null;

  /// Asks the server's AI whether [reason] is good enough to loosen a block.
  /// Throws [UnlockCheckFailed] when there is no answer.
  Future<({bool allow, String message, int? minutes})> checkUnlock({
    required String what,
    required String because,
    required String reason,
    required String localTime,
    required int unlocksToday,
    required String source,
    required bool forPass,
  }) async {
    if (!signedIn) {
      throw const UnlockCheckFailed('Sign in to use the AI check.');
    }
    const offline = "Couldn't reach the AI. Try again in a moment.";
    try {
      final response = await client.functions
          .invoke(
            'unlock-check',
            body: {
              'what': what,
              'because': because,
              'reason': reason,
              'localTime': localTime,
              'unlocksToday': unlocksToday,
              // The server refuses other sources, whose passes never sync.
              if (syncableSource(source)) 'source': source,
              'forPass': forPass && syncableSource(source),
            },
          )
          .timeout(const Duration(seconds: 30));
      final data = response.data;
      if (data is! Map || data['allow'] is! bool) {
        throw const UnlockCheckFailed(offline);
      }
      return (
        allow: data['allow'] as bool,
        message: data['message'] is String ? data['message'] as String : '',
        minutes: data['minutes'] is int ? data['minutes'] as int : null,
      );
    } on FunctionException catch (error) {
      final details = error.details;
      final message = details is Map ? details['message'] : null;
      throw UnlockCheckFailed(message is String ? message : offline);
    } on TimeoutException {
      throw const UnlockCheckFailed(offline);
    }
  }

  Future<void> close() async {
    dispose();
    try {
      await _inFlight;
    } catch (_) {
      /* Pending observations remain retryable. */
    }
    try {
      await _reloading;
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _wake = null;
    _timer?.cancel();
    unawaited(_auth?.cancel());
    super.dispose();
  }
}
