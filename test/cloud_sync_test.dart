import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:grindset/app.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/data/cloud_sync.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/device_data.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const _owner = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';

class _Windows extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  Future<bool> setWindowsStudyHotkey(bool enabled) async => false;
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => const {};
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
}

class _Android extends NativeTracker {
  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => true;
}

class _CloudServer {
  late final HttpServer server;
  final rows = <Map<String, dynamic>>[];
  final uploaded = <Map<String, dynamic>>[];
  final passes = <Map<String, dynamic>>[];
  final studies = <Map<String, dynamic>>[];
  final sharedRows = <Map<String, dynamic>>[];
  final sharedUploads = <Map<String, dynamic>>[];
  final receipts = <String, Map<String, dynamic>>{};
  final receiptRequests = <String, String>{};
  int sharedRevision = 0;
  int sharedDownloads = 0;
  int uploads = 0;
  int downloads = 0;
  int unlockStatus = 200;
  Map<String, dynamic> unlockResponse = {'allow': true, 'message': 'Okay.'};
  final unlockRequests = <Map<String, dynamic>>[];
  final downloadedSince = <String>[];
  final usageRequests = <Map<String, String>>[];
  final usageReceived = <int>[];
  // The server's own clock, which stamps devices and changed usage.
  DateTime Function() clock = DateTime.now;
  bool sendServerTime = true;
  // Time that passes while the device registration is on its way, each way.
  void Function()? deviceDelay;
  final requests = <String>[];
  bool failPassDownloads = false;
  int? failUsageRequest;
  void Function()? afterUsagePage;
  bool failUploads = false;
  bool failPasses = false;
  final refusedPasses = <String>{};
  int passUploads = 0;
  // Applies the server's focus/active rules against the real clock.
  bool focusRules = false;
  bool failStudyDeletes = false;
  final studyDeletes = <String>[];
  Map<String, dynamic>? earnedTime;
  final earnedUploads = <Map<String, dynamic>>[];
  final earnedExpected = <String?>[];
  void Function()? beforeEarnedSave;
  // The time the server's trigger gives a row turned on.
  DateTime earnedClock = DateTime.utc(2026, 11, 10, 10, 1);
  // Whether the server remembers the start of a row that is turned off.
  bool earnedKeepsStart = true;
  bool failEarnedOn = false;

  /// The devices that registered. Unlike [deviceLabels], which always lists a
  /// phone, these say whether anyone else joined the account.
  final registered = <String>{};

  // Like touch_earned_time(): every save has a later time than the last.
  int _earnedSaves = 0;
  String _earnedStamp() => DateTime.utc(2026, 11, 10)
      .add(Duration(microseconds: ++_earnedSaves))
      .toIso8601String()
      .replaceFirst('Z', '+00:00');

  /// Like set_earned_time_enabled_at().
  Map<String, dynamic> _saveEarnedTime(Map<String, dynamic> row) {
    final before = earnedTime;
    final wasOn = before?['enabled'] == true;
    final at = earnedClock.toIso8601String();
    Object? enabledAt;
    Object? turnedOffAt;
    Object? keptStart;
    if (row['enabled'] != true) {
      turnedOffAt = before == null || wasOn ? at : before['turned_off_at'];
      keptStart = wasOn ? before!['enabled_at'] : before?['kept_start'];
    } else if (wasOn) {
      enabledAt = before!['enabled_at'];
    } else {
      final offAt = before?['turned_off_at'] as String?;
      final zone = sharedRows
          .where((r) => r['kind'] == 'setting' && r['id'] == 'timezone')
          .firstOrNull?['value'] as Map?;
      final today = accountDay(
        earnedClock,
        tz.getLocation(zone?['timezone'] as String? ?? 'UTC'),
      ).$1;
      enabledAt = offAt != null && !DateTime.parse(offAt).isBefore(today)
          ? before!['kept_start']
          : at;
    }
    return {
      'user_id': row['user_id'],
      'enabled': row['enabled'],
      'focus_minutes': row['focus_minutes'],
      'updated_at': _earnedStamp(),
      'enabled_at': enabledAt,
      if (earnedKeepsStart) ...{
        'turned_off_at': turnedOffAt,
        'kept_start': keptStart,
      },
    };
  }
  final revoked = <String>{};
  final deviceLabels = <String, String>{'phone': 'Android device'};
  final renamed = <({String id, String label})>[];
  bool trackAllDevices = false;
  bool refuseDevices = false;

  /// What Auth answers about a sign-in that is over, as a code.
  String? endedSession;
  int loseSharedAcks = 0;
  Completer<void>? studyGate;
  Completer<void>? studyArrived;
  Completer<void>? uploadGate;
  Completer<void>? uploadArrived;
  Completer<void>? earnedGate;
  Completer<void>? earnedArrived;
  Completer<void>? devicesGate;
  Completer<void>? devicesArrived;

  /// The server refuses a start more than 5 minutes after its own time.
  bool _tooFarAhead(Object? startedAt) => DateTime.parse(
    startedAt as String,
  ).isAfter(clock().add(const Duration(minutes: 5)));

  String _stamp([DateTime? at]) =>
      (at ?? clock()).toUtc().toIso8601String().replaceFirst('Z', '+00:00');

  /// Stores usage as the server does: a row only grows, and gets a new
  /// change time when it is added or grows. [at] is that time.
  void saveUsage(Map<String, dynamic> row, {DateTime? at}) {
    final stored = rows.where((r) => r['id'] == row['id']).firstOrNull;
    if (stored == null) {
      rows.add({...row, 'updated_at': _stamp(at)});
    } else if (DateTime.parse(
      row['ended_at'] as String,
    ).isAfter(DateTime.parse(stored['ended_at'] as String))) {
      stored['ended_at'] = row['ended_at'];
      stored['updated_at'] = _stamp(at);
    }
  }

  List<Map<String, dynamic>> _usagePage(Map<String, String> query) {
    DateTime time(Object? value) => DateTime.parse(value as String);
    bool Function(DateTime)? bound(String? filter) => switch (filter) {
      null => null,
      _ when filter.startsWith('gte.') =>
        (value) => !value.isBefore(time(filter.substring(4))),
      _ when filter.startsWith('gt.') =>
        (value) => value.isAfter(time(filter.substring(3))),
      _ => throw FormatException('Unexpected filter: $filter'),
    };
    final ended = bound(query['ended_at']);
    final changed = bound(query['updated_at']);
    final device = query['device_id'];
    if (device != null) expect(device, startsWith('neq.'));
    (DateTime, String)? key;
    if (query['or'] case final filter?) {
      final parts = RegExp(
        r'^\(updated_at\.gt\."([^"]*)",id\.gt\."((?:[^"\\]|\\.)*)"\)$',
      ).firstMatch(filter)!;
      key = (
        time(parts[1]),
        parts[2]!.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!),
      );
    }
    for (final row in rows) {
      row['updated_at'] ??= _stamp();
    }
    final found = [
      for (final row in rows)
        if ((ended == null || ended(time(row['ended_at']))) &&
            (changed == null || changed(time(row['updated_at']))) &&
            (device == null || row['device_id'] != device.substring(4)) &&
            (key == null ||
                time(row['updated_at']).isAfter(key.$1) ||
                (row['id'] as String).compareTo(key.$2) > 0))
          row,
    ];
    final order = [
      for (final part in query['order']!.split(',')) part.split('.'),
    ];
    found.sort((a, b) {
      for (final [column, direction, ...] in order) {
        final result = column == 'id'
            ? (a['id'] as String).compareTo(b['id'] as String)
            : time(a[column]).compareTo(time(b[column]));
        if (result != 0) return direction == 'desc' ? -result : result;
      }
      return 0;
    });
    return [
      for (final row
          in found
              .skip(int.parse(query['offset'] ?? '0'))
              .take(int.parse(query['limit'] ?? '500')))
        Map.of(row),
    ];
  }

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final path = request.uri.path;
      Object response = <Object>[];
      requests.add(
        [
          request.method,
          path.split('/').last,
          if (path.endsWith('apply_shared_changes'))
            [
              for (final change in (jsonDecode(body) as Map)['p_changes'] as List)
                (change as Map)['kind'],
            ].join(','),
        ].join(' '),
      );
      if (path == '/auth/v1/token') {
        final user = (jsonDecode(body) as Map)['email'] == 'other@example.test'
            ? _other
            : _owner;
        String part(Object value) => base64Url
            .encode(utf8.encode(jsonEncode(value)))
            .replaceAll('=', '');
        final token =
            '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': user, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.signature';
        response = {
          'access_token': token,
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'test-refresh',
          'user': {
            'id': user,
            'aud': 'authenticated',
            'email': 'fixture@example.test',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-11-10T00:00:00Z',
          },
        };
      } else if (path == '/auth/v1/user' && endedSession != null) {
        request.response.statusCode = 403;
        response = {
          'code': 403,
          'error_code': endedSession,
          'msg': 'Does not exist',
        };
      } else if (path == '/auth/v1/logout') {
        request.response.statusCode = 204;
      } else if (path == '/rest/v1/rpc/apply_shared_changes') {
        final payload = jsonDecode(body) as Map;
        expect(
          payload['p_expected_owner'],
          _owner,
          reason: 'An account change must not rebind pending mutations.',
        );
        final changes = payload['p_changes'] as List;
        final results = <Map<String, dynamic>>[];
        var reusedId = false;
        final refused = changes.any((item) {
          final change = item as Map;
          final value = change['value'] as Map?;
          return {'focus', 'session'}.contains(change['kind']) &&
              value != null &&
              !receipts.containsKey(change['mutation_id']) &&
              _tooFarAhead(value['started_at']);
        });
        for (final item in refused ? const [] : changes) {
          final change = Map<String, dynamic>.from(item as Map);
          final nonce = change['mutation_id'] as String;
          final sent = receiptRequests.putIfAbsent(
            nonce,
            () => jsonEncode(change),
          );
          if (sent != jsonEncode(change)) {
            reusedId = true;
            break;
          }
          if (receipts.containsKey(nonce)) {
            results.add(receipts[nonce]!);
            continue;
          }
          sharedUploads.add(change);
          var current = sharedRows
              .where(
                (row) =>
                    row['kind'] == change['kind'] && row['id'] == change['id'],
              )
              .firstOrNull;
          var applied = (current?['revision'] ?? 0) == change['base_revision'];
          final shared = current?['value'] as Map?;
          final incoming = change['value'] as Map?;
          if (focusRules &&
              change['kind'] == 'focus' &&
              shared != null &&
              incoming != null) {
            DateTime ends(Map value) =>
                DateTime.parse(value['ended_at'] as String);
            String root(Map value) => (value['id'] as String).split('+').first;
            final paused = shared['paused_left_ms'] != null;
            if (shared['id'] == incoming['id']) {
              expect(incoming['phase'], shared['phase']);
              expect(
                DateTime.parse(incoming['started_at'] as String),
                DateTime.parse(shared['started_at'] as String),
              );
              if (ends(incoming).isAfter(ends(shared))) applied = false;
            } else {
              final now = clock();
              final end = ends(shared);
              if ((paused && root(incoming) != root(shared)) ||
                  (end.isAfter(now) &&
                      (end.isAfter(
                            DateTime.parse(incoming['started_at'] as String),
                          ) ||
                          end.isAfter(now.add(const Duration(minutes: 1)))))) {
                applied = false;
              } else if (!paused &&
                  !DateTime.parse(
                    incoming['started_at'] as String,
                  ).isBefore(end) &&
                  ends(incoming).isAfter(end)) {
                applied = true;
              }
            }
          }
          if (applied) {
            sharedRows.remove(current);
            current = {
              'kind': change['kind'],
              'id': change['id'],
              'revision': ++sharedRevision,
              'value': change['value'],
            };
            sharedRows.add(current);
          }
          final result = {
            'mutation_id': nonce,
            'applied': applied,
            'record': current,
          };
          receipts[nonce] = result;
          results.add(result);
        }
        response = results;
        if (refused) {
          request.response.statusCode = 400;
          response = {
            'code': 'P0001',
            'message': 'Invalid session dates or device clock',
          };
        } else if (reusedId) {
          request.response.statusCode = 400;
          response = {
            'code': 'P0001',
            'message': 'Mutation identifiers are immutable',
          };
        } else if (loseSharedAcks > 0) {
          // Applied on the server, but the answer never arrives.
          loseSharedAcks--;
          request.response.statusCode = 503;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        }
      } else if (path == '/rest/v1/shared_state') {
        sharedDownloads++;
        final cursor = int.parse(
          (request.uri.queryParameters['revision'] ?? 'gt.0').substring(3),
        );
        final descending =
            request.uri.queryParameters['order']?.startsWith('revision.desc') ??
            false;
        final ordered =
            sharedRows.where((r) => (r['revision'] as int) > cursor).toList()
              ..sort((a, b) {
                final order = (a['revision'] as int).compareTo(
                  b['revision'] as int,
                );
                return descending ? -order : order;
              });
        response = ordered
            .take(int.parse(request.uri.queryParameters['limit'] ?? '500'))
            .toList();
      } else if (path == '/rest/v1/ai_passes' && request.method == 'POST') {
        // ON CONFLICT DO NOTHING, as the app asks for.
        expect(request.headers.value('prefer'), contains('ignore-duplicates'));
        final batch = jsonDecode(body) as List;
        passUploads++;
        if (failPasses) {
          request.response.statusCode = 503;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        } else if (batch.any((row) => _tooFarAhead(row['started_at']))) {
          request.response.statusCode = 400;
          response = {
            'code': '22007',
            'message': 'Exempt period start is too far in the future',
          };
        } else if (batch.any((row) => refusedPasses.contains(row['id']))) {
          // Like require_pass_grant: one refused pass fails the whole insert.
          request.response.statusCode = 403;
          response = {
            'code': '42501',
            'message': 'No AI check allowed this pass',
          };
        } else {
          for (final row in batch) {
            if (!passes.any((p) => p['id'] == (row as Map)['id'])) {
              passes.add(Map<String, dynamic>.from(row as Map));
            }
          }
        }
      } else if (path == '/rest/v1/ai_passes') {
        downloadedSince.add(request.uri.queryParameters['ended_at']!);
        final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
        final limit = int.parse(request.uri.queryParameters['limit'] ?? '500');
        response = passes.skip(offset).take(limit).toList();
        if (failPassDownloads) {
          request.response.statusCode = 500;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        }
      } else if (path == '/rest/v1/study_periods' && request.method == 'POST') {
        if (!(studyArrived?.isCompleted ?? true)) studyArrived!.complete();
        await studyGate?.future;
        final batch = jsonDecode(body) as List;
        final refused = batch.any((row) => _tooFarAhead(row['started_at']));
        if (refused) {
          request.response.statusCode = 400;
          response = {
            'code': '22007',
            'message': 'Exempt period start is too far in the future',
          };
        }
        for (final row in refused ? const [] : batch) {
          final incoming = Map<String, dynamic>.from(row as Map);
          final existingIndex = studies.indexWhere(
            (p) => p['id'] == incoming['id'],
          );
          if (existingIndex < 0) {
            studies.add(incoming);
          } else {
            final currentEnd = DateTime.parse(
              studies[existingIndex]['ended_at'] as String,
            );
            final nextEnd = DateTime.parse(incoming['ended_at'] as String);
            if (nextEnd.isAfter(currentEnd)) {
              studies[existingIndex] = {
                ...studies[existingIndex],
                'ended_at': incoming['ended_at'],
              };
            }
          }
        }
      } else if (path == '/rest/v1/study_periods' &&
          request.method == 'DELETE') {
        expect(request.uri.queryParameters['user_id'], 'eq.$_owner');
        if (failStudyDeletes) {
          request.response.statusCode = 503;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        } else {
          final filter = request.uri.queryParameters['id']!;
          final ids = filter
              .substring(4, filter.length - 1)
              .split(',')
              .map((id) => id.replaceAll('"', ''))
              .toSet();
          studyDeletes.addAll(ids);
          studies.removeWhere((row) => ids.contains(row['id']));
        }
      } else if (path == '/rest/v1/study_periods') {
        downloadedSince.add(request.uri.queryParameters['ended_at']!);
        final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
        final limit = int.parse(request.uri.queryParameters['limit'] ?? '500');
        response = studies.skip(offset).take(limit).toList();
      } else if (path == '/rest/v1/usage_intervals' &&
          request.method == 'POST') {
        uploads++;
        if (!(uploadArrived?.isCompleted ?? true)) uploadArrived!.complete();
        await uploadGate?.future;
        if (failUploads) {
          request.response.statusCode = 503;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        } else if ((jsonDecode(body) as List).any(
          (row) => _tooFarAhead(row['ended_at']),
        )) {
          request.response.statusCode = 400;
          response = {
            'code': '22007',
            'message': 'Usage is too far in the future',
          };
        } else if ((jsonDecode(body) as List).any(
          (row) =>
              (row['id'] as String).length > 200 ||
              DateTime.parse(row['ended_at'] as String).difference(
                    DateTime.parse(row['started_at'] as String),
                  ) >
                  const Duration(hours: 25),
        )) {
          request.response.statusCode = 400;
          response = {
            'code': '23514',
            'message': 'new row for relation "usage_intervals" violates check constraint "usage_length"',
          };
        } else if ((jsonDecode(body) as List).any(
          (row) =>
              (row['source'] as String).startsWith('windows:') &&
              !(row['source'] as String).endsWith('.exe'),
        )) {
          // Like the usage_source_identifier check: one bad row fails all.
          request.response.statusCode = 400;
          response = {
            'code': '23514',
            'message': 'new row for relation "usage_intervals" violates check constraint "usage_source_identifier"',
          };
        } else {
          for (final row in jsonDecode(body) as List) {
            uploaded.add(Map<String, dynamic>.from(row as Map));
            saveUsage(uploaded.last);
          }
        }
      } else if (path == '/rest/v1/usage_intervals') {
        downloads++;
        usageRequests.add(request.uri.queryParameters);
        // The client repeats a download by itself after a 503.
        if (downloads == failUsageRequest) {
          request.response.statusCode = 500;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        } else {
          final page = _usagePage(request.uri.queryParameters);
          usageReceived.add(page.length);
          response = page;
          afterUsagePage?.call();
        }
      } else if (path == '/rest/v1/devices' && request.method == 'GET') {
        final others = request.uri.queryParameters['id'];
        final labels = others != null && others.startsWith('neq.')
            ? {
                for (final id in registered)
                  if (id != others.substring(4)) id: deviceLabels[id]!,
              }
            : Map.of(deviceLabels);
        if (!(devicesArrived?.isCompleted ?? true)) devicesArrived!.complete();
        await devicesGate?.future;
        final entries = trackAllDevices || (others?.startsWith('neq.') ?? false)
            ? labels.entries
            : labels.entries.where((e) => e.key == 'phone');
        response = [
          for (final entry in entries)
            {
              'user_id': _owner,
              'id': entry.key,
              'label': entry.value,
              'platform': entry.key == 'phone' ? 'Android' : 'Windows',
              'last_seen_at': '2026-11-10T10:00:00Z',
              'revoked_at': revoked.contains(entry.key)
                  ? '2026-11-10T10:00:00Z'
                  : null,
            },
        ];
      } else if (path == '/rest/v1/devices' && request.method == 'POST') {
        final decoded = jsonDecode(body);
        final upserted = [
          for (final row in decoded is List ? decoded : [decoded])
            Map<String, dynamic>.from(row as Map),
        ];
        // Like guard_device(): BEFORE INSERT runs before ON CONFLICT.
        if (refuseDevices || upserted.any((row) => revoked.contains(row['id']))) {
          request.response.statusCode = 403;
          response = {
            'code': '42501',
            'message': 'This device was removed from the account',
          };
        } else {
          deviceDelay?.call();
          registered.addAll(upserted.map((row) => row['id'] as String));
          response = [
            for (final row in upserted)
              {
                ...row,
                'label': deviceLabels.putIfAbsent(
                  row['id'] as String,
                  () => row['label'] as String,
                ),
                'revoked_at': null,
                if (sendServerTime) 'last_seen_at': _stamp(),
              },
          ];
          deviceDelay?.call();
        }
      } else if (path == '/rest/v1/rpc/rename_device') {
        final params = jsonDecode(body) as Map;
        final id = params['p_device_id'] as String;
        final label = (params['p_label'] as String).trim();
        if (label.isEmpty || label.length > 120) {
          request.response.statusCode = 400;
          response = {'code': '22023', 'message': 'Invalid device name'};
        } else {
          renamed.add((id: id, label: label));
          if (!revoked.contains(id)) deviceLabels[id] = label;
          request.response.statusCode = 204;
        }
      } else if (path == '/rest/v1/rpc/revoke_device') {
        revoked.add((jsonDecode(body) as Map)['p_device_id'] as String);
        request.response.statusCode = 204;
      } else if (path == '/rest/v1/rpc/save_earned_time') {
        if (!(earnedArrived?.isCompleted ?? true)) earnedArrived!.complete();
        await earnedGate?.future;
        final params = jsonDecode(body) as Map;
        final row = <String, dynamic>{
          'user_id': _owner,
          'enabled': params['p_enabled'],
          'focus_minutes': params['p_focus_minutes'],
        };
        final expected = params['p_expected_updated_at'] as String?;
        earnedExpected.add(expected);
        beforeEarnedSave?.call();
        earnedUploads.add(Map.of(row));
        if (expected != null &&
            earnedTime != null &&
            earnedTime!['updated_at'] != expected) {
          response = earnedTime!;
        } else if (failEarnedOn && row['enabled'] == true) {
          request.response.statusCode = 500;
          response = {'code': 'OFFLINE_TEST', 'message': 'Network unavailable'};
        } else {
          if (params['p_keep_day'] == true && earnedTime == null) {
            earnedTime = _saveEarnedTime({...row, 'enabled': false});
          }
          earnedTime = _saveEarnedTime(row);
          response = earnedTime!;
        }
      } else if (path == '/rest/v1/earned_time') {
        earnedTime?.putIfAbsent('updated_at', _earnedStamp);
        response = [?earnedTime];
      } else if (path == '/functions/v1/unlock-check') {
        unlockRequests.add(Map<String, dynamic>.from(jsonDecode(body) as Map));
        request.response.statusCode = unlockStatus;
        response = unlockResponse;
      } else {
        request.response.statusCode = 404;
        response = {'message': 'Unexpected request: $path'};
      }
      request.response.headers.contentType = ContentType.json;
      if (request.response.statusCode != 204) {
        request.response.write(jsonEncode(response));
      }
      await request.response.close();
    });
  }

  String get url => 'http://127.0.0.1:${server.port}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These tests exercise real loopback HTTP, not a widget fake network.
  HttpOverrides.global = null;
  setUpAll(tzdata.initializeTimeZones);
  late _CloudServer server;
  late SupabaseClient client;
  late LocalStore store;
  late CloudSync sync;
  late DateTime Function() deviceClock;
  final since = DateTime.utc(2026, 11, 10);
  UsageInterval interval(
    String id, {
    String device = 'desktop',
    int minutes = 1,
    int hour = 9,
    String source = 'web:example.test',
  }) => UsageInterval(
    id: id,
    deviceId: device,
    source: source,
    start: since.add(Duration(hours: hour)),
    end: since.add(Duration(hours: hour, minutes: minutes)),
  );

  setUp(() async {
    server = _CloudServer();
    await server.start();
    client = SupabaseClient(
      server.url,
      'test-publishable-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    store = LocalStore.memory();
    deviceClock = DateTime.now;
    sync = CloudSync(client: client, store: store, clock: () => deviceClock());
    await client.auth.signInWithPassword(
      email: 'owner@example.test',
      password: 'test-password-only',
    );
  });
  tearDown(() async {
    await sync.close();
    await client.dispose();
    await server.server.close(force: true);
    await store.close();
  });

  test(
    'automatic sync uploads pending usage and downloads every confirmed page',
    () async {
      await store.putUsage(interval('local'));
      server.rows.addAll(
        List.generate(
          513,
          (i) => {
            ...interval('remote-$i', device: 'phone').toJson(),
            'user_id': _owner,
          },
        ),
      );
      final downloaded = Completer<void>();
      await sync.startAutomatic(
        deviceId: 'desktop',
        platform: 'Windows',
        since: () => since,
        onDownloaded: () async {
          if (!downloaded.isCompleted) downloaded.complete();
        },
      );
      await downloaded.future.timeout(const Duration(seconds: 5));
      expect(server.uploaded.single['id'], 'local');
      expect(server.uploaded.single['user_id'], _owner);
      expect(server.downloads, 2);
      expect(await store.usage(), hasLength(514));
      expect(await store.usage(pendingOnly: true), isEmpty);
      expect(sync.lastSync, isNotNull);
      expect(sync.lastError, isNull);
    },
  );

  test('usage the server cannot accept stays on this device instead of blocking the rest', () async {
    // An installer runs as setup.tmp, not an .exe.
    await store.putUsage(
      interval('installer', source: 'windows:grindset-setup.tmp'),
    );
    await store.putUsage(interval('browser', source: 'windows:zen.exe'));
    final downloaded = Completer<void>();
    await sync.startAutomatic(
      deviceId: 'desktop',
      platform: 'Windows',
      since: () => since,
      onDownloaded: () async {
        if (!downloaded.isCompleted) downloaded.complete();
      },
    );
    await downloaded.future.timeout(const Duration(seconds: 5));
    expect(sync.lastError, isNull);
    expect(server.uploaded.map((row) => row['id']), ['browser']);
    expect(await store.usage(pendingOnly: true), isEmpty);
    // Still shown in this device's Activity.
    expect(
      (await store.usage()).map((i) => i.source),
      contains('windows:grindset-setup.tmp'),
    );
  });

  // Source: "if AI pass, then like it shouldnt be like owed", on any device:
  // pass time leaves earned minutes unchanged on a second one.
  test('time under an AI pass is not counted on another device', () async {
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final now = DateTime.utc(2026, 11, 10, 10);
    const video = 'android:com.google.android.youtube';
    final otherStore = LocalStore.memory();
    final otherSync = CloudSync(client: client, store: otherStore);
    final phone = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    final desktop = AppController(
      store: otherStore,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(() async {
      phone.dispose();
      desktop.dispose();
      await otherSync.close();
      await otherStore.close();
    });
    await phone.initialize(poll: false);
    await desktop.initialize(poll: false);
    await phone.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: [video],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    phone.askAi = ({
      required what,
      required because,
      required reason,
      required localTime,
      required unlocksToday,
      required source,
      required forPass,
    }) async => (allow: true, message: 'Okay.', minutes: 10);
    await phone.requestPass(video, name: 'YouTube', reason: 'Class');
    await store.putUsage(
      UsageInterval(
        id: 'under-pass',
        deviceId: phone.deviceId,
        source: video,
        start: now,
        end: now.add(const Duration(minutes: 8)),
      ),
    );
    await sync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    expect(server.passes.single, containsPair('source', video));
    expect(server.passes.single, containsPair('user_id', _owner));
    expect(await store.aiPasses(pendingOnly: true), isEmpty);

    await otherSync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();
    // 25 focused minutes on the account earn 5, read 10 minutes later.
    final later = AppController(
      store: otherStore,
      tracker: NativeTracker(),
      clock: () => now.add(const Duration(minutes: 10)),
    );
    addTearDown(later.dispose);
    await later.initialize(poll: false);
    later.history = [
      FocusSession(
        id: 'focus',
        phase: SessionPhase.focus,
        start: now.subtract(const Duration(hours: 1)),
        end: now.subtract(const Duration(minutes: 35)),
      ),
    ];
    expect(later.usage.map((i) => i.id), contains('under-pass'));
    expect(later.earnedLeft, 5);
    expect(later.ruleUsage(later.rules.single), const Duration(minutes: 8));
  });

  // Source: study time "doesn't eat the daily fun budget" on any device: the
  // ended period reaches the account, the running one stays here.
  test('ended study periods go up once; others\' come down and count on '
      'this device', () async {
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final now = DateTime.utc(2026, 11, 10, 10);
    const video = 'android:com.google.android.youtube';
    final otherStore = LocalStore.memory();
    final otherSync = CloudSync(client: client, store: otherStore);
    addTearDown(() async {
      await otherSync.close();
      await otherStore.close();
    });
    await store.putStudyPeriods([
      StudyPeriod(
        id: 'ended',
        deviceId: 'phone',
        source: video,
        start: now,
        end: now.add(const Duration(minutes: 20)),
      ),
      StudyPeriod(
        id: 'local-only',
        deviceId: 'phone',
        source: 'windows:setup.tmp',
        start: now,
        end: now.add(const Duration(minutes: 1)),
      ),
    ]);
    // The running period is only a setting on this device.
    await store.saveSetting(
      'active_study',
      jsonEncode({
        'id': 'running',
        'source': video,
        'started_at': now.add(const Duration(minutes: 30)).toIso8601String(),
        'seen_at': now.add(const Duration(minutes: 31)).toIso8601String(),
      }),
    );
    await store.putUsage(
      UsageInterval(
        id: 'studied',
        deviceId: 'phone',
        source: video,
        start: now,
        end: now.add(const Duration(minutes: 20)),
      ),
    );
    await sync.synchronize(
      deviceId: 'phone',
      platform: 'Android',
      since: since,
    );
    expect(server.studies.map((r) => r['id']), ['ended']);
    expect(server.studies.single, containsPair('user_id', _owner));
    expect(server.studies.single, containsPair('device_id', 'phone'));
    expect(await store.studyPeriods(pendingOnly: true), isEmpty);
    // A second sync sends nothing again.
    await sync.synchronize(
      deviceId: 'phone',
      platform: 'Android',
      since: since,
    );
    expect(server.studies, hasLength(1));

    await otherSync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    expect((await otherStore.studyPeriods()).map((p) => p.id), ['ended']);
    final desktop = AppController(
      store: otherStore,
      tracker: NativeTracker(),
      clock: () => now.add(const Duration(minutes: 25)),
    );
    addTearDown(desktop.dispose);
    await desktop.initialize(poll: false);
    await desktop.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: [video],
        focusBlock: false,
        dailyMinutes: 10,
      ),
    );
    desktop.history = [
      FocusSession(
        id: 'focus',
        phase: SessionPhase.focus,
        start: now.subtract(const Duration(hours: 1)),
        end: now.subtract(const Duration(minutes: 35)),
      ),
    ];
    expect(desktop.usage.map((i) => i.id), contains('studied'));
    expect(desktop.earnedLeft, 5);
    desktop.earnedTimeEnabled = false;
    expect(desktop.restrictionForSource(video), isNull);
  });

  // Source: undo "deletes those study periods locally and in Supabase, and
  // the deletion reaches the user's other devices on their next sync".
  test('an undone study period leaves the account, even after a failed '
      'try, and other devices drop it on their next sync', () async {
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final now = DateTime.utc(2026, 11, 10, 10);
    const video = 'android:com.google.android.youtube';
    StudyPeriod period(String id, String device, {String source = video}) =>
        StudyPeriod(
          id: id,
          deviceId: device,
          source: source,
          start: now,
          end: now.add(const Duration(minutes: 20)),
        );
    final otherStore = LocalStore.memory();
    final otherSync = CloudSync(client: client, store: otherStore);
    addTearDown(() async {
      await otherSync.close();
      await otherStore.close();
    });
    await store.putStudyPeriods([period('undone', 'phone'), period('kept', 'phone')]);
    await sync.synchronize(deviceId: 'phone', platform: 'Android', since: since);
    await otherStore.putStudyPeriods([
      period('desktop-local', 'desktop', source: 'windows:setup.tmp'),
    ]);
    await otherSync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    expect(
      (await otherStore.studyPeriods()).map((p) => p.id),
      unorderedEquals(['undone', 'kept', 'desktop-local']),
    );

    await store.deleteStudyPeriods(['undone']);
    server.failStudyDeletes = true;
    await expectLater(
      sync.synchronize(deviceId: 'phone', platform: 'Android', since: since),
      throwsA(anything),
    );
    expect(server.studies.map((r) => r['id']), contains('undone'));
    expect(await store.removedStudyPeriods(), {'undone'});
    expect((await store.studyPeriods()).map((p) => p.id), ['kept']);

    server.failStudyDeletes = false;
    await sync.synchronize(deviceId: 'phone', platform: 'Android', since: since);
    expect(server.studyDeletes, ['undone']);
    expect(server.studies.map((r) => r['id']), ['kept']);
    expect(await store.removedStudyPeriods(), isEmpty);
    expect((await store.studyPeriods()).map((p) => p.id), ['kept']);

    await otherSync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    expect(
      (await otherStore.studyPeriods()).map((p) => p.id),
      unorderedEquals(['kept', 'desktop-local']),
    );
    // Nothing more to remove on the next sync.
    await sync.synchronize(deviceId: 'phone', platform: 'Android', since: since);
    expect(server.studyDeletes, ['undone']);
  });

  test(
    'the AI unlock check sends the reason and returns the verdict',
    () async {
      Future<({bool allow, String message, int? minutes})> ask({
        String source = 'web:youtube.com',
        bool forPass = true,
      }) =>
          sync.checkUnlock(
            what: 'end this focus session early',
            because: 'during your focus session',
            reason: 'Teacher needs the YouTube link',
            localTime: 'Tue 10:05 AM',
            unlocksToday: 1,
            source: source,
            forPass: forPass,
          );
      final allowed = await ask();
      expect(allowed.allow, isTrue);
      expect(allowed.minutes, isNull);
      expect(server.unlockRequests.single, {
        'what': 'end this focus session early',
        'because': 'during your focus session',
        'reason': 'Teacher needs the YouTube link',
        'localTime': 'Tue 10:05 AM',
        'unlocksToday': 1,
        'source': 'web:youtube.com',
        'forPass': true,
      });
      await ask(forPass: false);
      expect(server.unlockRequests.last, containsPair('forPass', false));
      // A pass for a source the server refuses never syncs, so it gets none.
      await ask(source: 'windows:setup.tmp');
      expect(server.unlockRequests.last, containsPair('forPass', false));
      expect(server.unlockRequests.last, isNot(contains('source')));
      server.unlockRequests.removeRange(1, 3);

      server.unlockResponse = {'allow': true, 'message': 'Okay.', 'minutes': 3};
      expect((await ask()).minutes, 3);

      server.unlockResponse = {'allow': false, 'message': 'That can wait.'};
      final denied = await ask();
      expect(denied.allow, isFalse);
      expect(denied.message, 'That can wait.');

      // No key on the server yet: the server's own message is shown.
      server
        ..unlockStatus = 503
        ..unlockResponse = {
          'error': 'not_configured',
          'message': "The AI check isn't set up on the server yet.",
        };
      await expectLater(
        ask(),
        throwsA(
          isA<UnlockCheckFailed>().having(
            (e) => e.message,
            'message',
            "The AI check isn't set up on the server yet.",
          ),
        ),
      );

      await client.auth.signOut();
      await expectLater(ask(), throwsA(isA<UnlockCheckFailed>()));
      expect(server.unlockRequests, hasLength(4));
    },
  );

  test('the AI check is offered only while signed in', () async {
    await sync.startAutomatic(
      deviceId: 'desktop',
      platform: 'Windows',
      since: () => since,
      onDownloaded: () async {},
    );
    var offered = sync.aiCheck != null;
    sync.addListener(() => offered = sync.aiCheck != null);
    expect(offered, isTrue);

    await client.auth.signOut();
    await pumpEventQueue();
    expect(offered, isFalse);

    await client.auth.signInWithPassword(
      email: 'owner@example.test',
      password: 'test-password-only',
    );
    await pumpEventQueue();
    expect(offered, isTrue);
  });

  test(
    'the first sync fetches the past week, later ones only today of the '
    'passes and study periods',
    () async {
      Future<void> once() => sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      await once();
      await once();
      final week =
          'gt.${since.subtract(const Duration(days: 7)).toIso8601String()}';
      final today = 'gt.${since.toIso8601String()}';
      expect(server.downloadedSince, [week, week, today, today]);
      expect(server.usageRequests.map((q) => q['ended_at']), [week, null]);
    },
  );

  group('usage of other devices', () {
    late DateTime now;
    setUp(() {
      now = DateTime.utc(2026, 11, 10, 12, 0, 0, 123, 456);
      server.clock = () => now;
    });
    void wait(Duration time) => now = now.add(time);
    Future<void> once([CloudSync? device]) => (device ?? sync).synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    void fromPhone(String id, {int minutes = 1, DateTime? at}) =>
        server.saveUsage({
          ...interval(id, device: 'phone', minutes: minutes).toJson(),
          'user_id': _owner,
        }, at: at);
    Future<int> received([CloudSync? device]) async {
      server.usageReceived.clear();
      await once(device);
      return server.usageReceived.fold<int>(0, (a, b) => a + b);
    }

    Future<Map<String, DateTime>> stored() async => {
      for (final usage in await store.usage()) usage.id: usage.end,
    };

    test('arrives, and is not sent again once two minutes have passed, also '
        'after 800 rows at once', () async {
      await once();
      wait(const Duration(seconds: 30));
      for (var i = 0; i < 800; i++) {
        fromPhone('phone-$i');
      }
      wait(const Duration(seconds: 1));
      expect(await received(), 800);
      expect(await stored(), hasLength(800));
      for (var i = 0; i < 4; i++) {
        wait(const Duration(seconds: 30));
        await once();
      }
      for (var i = 0; i < 3; i++) {
        wait(const Duration(seconds: 30));
        expect(await received(), 0);
      }
      wait(const Duration(hours: 2));
      expect(await received(), 0);
    });

    test('still arrives when it commits late with an earlier time', () async {
      await once();
      wait(const Duration(minutes: 5));
      fromPhone('seen');
      await once();
      fromPhone('late', at: now.subtract(const Duration(seconds: 110)));
      wait(const Duration(seconds: 30));
      await once();
      expect((await stored()).keys, unorderedEquals(['seen', 'late']));
    });

    test('arrives when another device extends it', () async {
      fromPhone('growing');
      await once();
      wait(const Duration(hours: 3));
      await once();
      fromPhone('growing', minutes: 9);
      wait(const Duration(seconds: 30));
      expect(await received(), 1);
      expect(await stored(), {
        'growing': interval('growing', minutes: 9).end,
      });
    });

    test('arrives when it is uploaded days late', () async {
      await once();
      wait(const Duration(days: 30));
      await once();
      final day = since.subtract(const Duration(days: 20));
      server.saveUsage({
        ...UsageInterval(
          id: 'offline',
          deviceId: 'phone',
          source: 'web:example.test',
          start: day,
          end: day.add(const Duration(minutes: 5)),
        ).toJson(),
        'user_id': _owner,
      });
      wait(const Duration(seconds: 30));
      expect(await received(), 1);
      expect((await stored()).keys, ['offline']);
    });

    test('arrives without gaps when a row changes between two pages', () async {
      await once();
      wait(const Duration(minutes: 5));
      // Ids can hold any text, and one upload can stamp rows alike.
      String id(int i) => 'phone:web:a,(b)."\\$i';
      for (var i = 0; i < 1300; i++) {
        fromPhone(id(i), at: now.add(Duration(microseconds: i ~/ 600)));
      }
      final all = [for (final row in server.rows) row['id'] as String];
      wait(const Duration(seconds: 1));
      server.afterUsagePage = () {
        server.afterUsagePage = null;
        wait(const Duration(seconds: 1));
        final first = server.rows.map((r) => r['id'] as String).take(600);
        fromPhone(first.reduce((a, b) => a.compareTo(b) < 0 ? a : b), minutes: 7);
      };
      expect(await received(), 1301);
      expect((await stored()).keys, unorderedEquals(all));
      expect(
        (await stored()).values,
        contains(interval('changed', minutes: 7).end),
      );
      expect(server.usageRequests.last['updated_at'], endsWith('+00:00'));
    });

    test('is asked for again when its download stopped halfway', () async {
      await once();
      final cursor = await store.setting('usage_cursor');
      expect(cursor, isNotNull);
      wait(const Duration(minutes: 5));
      for (var i = 0; i < 700; i++) {
        fromPhone('phone-$i');
      }
      server.failUsageRequest = server.downloads + 2;
      wait(const Duration(minutes: 5));
      await expectLater(once(), throwsA(isA<PostgrestException>()));
      expect(await store.setting('usage_cursor'), cursor);
      expect(await stored(), hasLength(500));
      server.failPassDownloads = true;
      wait(const Duration(minutes: 5));
      await expectLater(once(), throwsA(isA<PostgrestException>()));
      expect(await store.setting('usage_cursor'), cursor);
      server.failPassDownloads = false;
      expect(await received(), 700);
      expect(await stored(), hasLength(700));
      expect(await store.setting('usage_cursor'), isNot(cursor));
    });

    test('is not asked for again after a restart, but is after a reset',
        () async {
      fromPhone('phone');
      await once();
      wait(const Duration(minutes: 5));
      await once();
      final restarted = CloudSync(client: client, store: store);
      addTearDown(restarted.close);
      wait(const Duration(seconds: 30));
      expect(await received(restarted), 0);
      expect(server.usageRequests.last['ended_at'], isNull);
      await store.clearLocalData();
      expect(await store.setting('usage_cursor'), isNull);
      expect(await received(restarted), 1);
      expect(server.usageRequests.last['ended_at'], isNotNull);
    });

    test('is all this device downloads after its first sync', () async {
      await store.putUsage(interval('before'));
      expect(await received(), 1);
      await store.putUsage(interval('own'));
      fromPhone('phone');
      wait(const Duration(seconds: 30));
      expect(await received(), 1);
      expect(server.uploaded.map((r) => r['id']), ['before', 'own']);
      expect((await stored()).keys, unorderedEquals(['before', 'own', 'phone']));
    });

    for (final (name, time) in [
      ('fast', DateTime.utc(2026, 6, 1, 12)),
      ('slow', DateTime.utc(2036, 6, 1, 12)),
    ]) {
      test('arrives the same on a device with a $name clock', () async {
        now = time;
        Map<String, dynamic> ending(String id) => {
          ...UsageInterval(
            id: id,
            deviceId: 'phone',
            source: 'web:example.test',
            start: now.subtract(const Duration(minutes: 5)),
            end: now.subtract(const Duration(minutes: 1)),
          ).toJson(),
          'user_id': _owner,
        };
        server.saveUsage(
          ending('first'),
          at: now.subtract(const Duration(minutes: 30)),
        );
        await sync.synchronize(
          deviceId: 'desktop',
          platform: 'Windows',
          since: DateTime.now().toUtc(),
        );
        expect((await stored()).keys, ['first']);
        expect(
          DateTime.parse((await store.setting('usage_cursor'))!),
          time,
        );
        wait(const Duration(minutes: 5));
        await once();
        wait(const Duration(minutes: 5));
        server.saveUsage(ending('second'));
        expect(await received(), 1);
        expect((await stored()).keys, unorderedEquals(['first', 'second']));
        wait(const Duration(minutes: 5));
        await once();
        expect(await received(), 0);
      });
    }

    test('keeps the last known server time when an answer has none', () async {
      server.sendServerTime = false;
      await once();
      expect(await store.setting('usage_cursor'), isNull);
      server.sendServerTime = true;
      await once();
      final cursor = await store.setting('usage_cursor');
      server.sendServerTime = false;
      wait(const Duration(minutes: 5));
      fromPhone('phone');
      expect(await received(), 1);
      expect(await store.setting('usage_cursor'), cursor);
    });
  });

  test('manual sync joins an in-flight upload and does not acknowledge newer usage', () async {
    final original = interval('growing');
    await store.putUsage(original);
    server.uploadGate = Completer<void>();
    server.uploadArrived = Completer<void>();
    final first = sync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    await server.uploadArrived!.future.timeout(const Duration(seconds: 5));
    var secondFinished = false;
    final second = sync
        .synchronize(deviceId: 'desktop', platform: 'Windows', since: since)
        .then((_) => secondFinished = true);
    await Future<void>.delayed(Duration.zero);
    expect(secondFinished, isFalse);
    await store.putUsage(interval('growing', minutes: 2));
    server.uploadGate!.complete();
    await Future.wait([first, second]);
    expect(server.uploads, 1);
    expect(
      (await store.usage(pendingOnly: true)).single.end,
      interval('growing', minutes: 2).end,
    );
  });

  test('device reset drains an in-flight upload before clearing its owner', () async {
    final controller = AppController(store: store, tracker: NativeTracker());
    addTearDown(controller.dispose);
    await controller.initialize(poll: false);
    await store.putUsage(interval('pending-before-reset'));
    server.uploadGate = Completer<void>();
    server.uploadArrived = Completer<void>();
    final upload = sync.synchronize(
      deviceId: controller.deviceId,
      platform: 'Windows',
      since: since,
    );
    final stopped = expectLater(upload, throwsStateError);
    await server.uploadArrived!.future;
    var finished = false;
    final reset = DeviceData(
      controller: controller,
      cloud: sync,
    ).reset().then((_) => finished = true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(finished, isFalse);
    expect(await store.setting('cloud_owner'), _owner);
    server.uploadGate!.complete();
    await reset;
    await stopped;
    expect(client.auth.currentUser, isNull);
    expect(await store.setting('cloud_owner'), isNull);
    expect(await store.usage(), isEmpty);
    expect(await SharedState(store).pending(), isEmpty);
    // The already-sent request may have reached the server. Local reset is not
    // an assertion that cloud history was deleted.
    expect(server.uploaded.single['id'], 'pending-before-reset');
  });

  AiPass pass(String id) => AiPass(
    id: id,
    deviceId: 'desktop',
    source: 'web:example.test',
    start: since.add(const Duration(hours: 9)),
    end: since.add(const Duration(hours: 9, minutes: 5)),
  );

  test(
    'a pass the server refuses stays on this device and sync carries on',
    () async {
      await store.putAiPasses([
        pass('refused'),
        pass('allowed'),
      ], pending: true);
      await store.putUsage(interval('after-passes'));
      server.refusedPasses.add('refused');
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(sync.lastError, isNull);
      expect(server.passes.map((p) => p['id']), ['allowed']);
      expect(await store.aiPasses(pendingOnly: true), isEmpty);
      expect(
        (await store.aiPasses()).map((p) => p.id),
        containsAll(['refused', 'allowed']),
      );
      expect(server.uploaded.map((row) => row['id']), ['after-passes']);
      expect(await store.usage(pendingOnly: true), isEmpty);
      // The next sync does not send the refused pass again.
      final sent = server.passUploads;
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(server.passUploads, sent);
      expect(sync.lastError, isNull);
    },
  );

  test('a pass upload that fails for another reason fails the sync', () async {
    await store.putAiPasses([pass('offline')], pending: true);
    await store.putUsage(interval('after-passes'));
    server.failPasses = true;
    await expectLater(
      sync.synchronize(deviceId: 'desktop', platform: 'Windows', since: since),
      throwsA(isA<PostgrestException>()),
    );
    expect(sync.lastError, contains('Network unavailable'));
    expect((await store.aiPasses(pendingOnly: true)).single.id, 'offline');
    expect(server.uploaded, isEmpty);
    expect((await store.usage(pendingOnly: true)).single.id, 'after-passes');
    server.failPasses = false;
    await sync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    expect(server.passes.single['id'], 'offline');
    expect(await store.aiPasses(pendingOnly: true), isEmpty);
  });

  test(
    'failed uploads keep pending observations and report stale sync status',
    () async {
      await store.putUsage(interval('offline'));
      server.failUploads = true;
      await expectLater(
        sync.synchronize(
          deviceId: 'desktop',
          platform: 'Windows',
          since: since,
        ),
        throwsA(isA<PostgrestException>()),
      );
      expect((await store.usage(pendingOnly: true)).single.id, 'offline');
      expect(sync.lastSync, isNull);
      expect(sync.lastError, contains('Network unavailable'));
      expect(sync.syncing, isFalse);
      server.failUploads = false;
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(await store.usage(pendingOnly: true), isEmpty);
      expect(sync.lastError, isNull);
    },
  );

  test('two devices share rules, timezone and timer, and a new rule blocks during focus on both', () async {
    var clock = since.add(const Duration(hours: 10));
    final desktop = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    await desktop.initialize(poll: false);
    // These represent two devices with independent executors, not shared SQLite.
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final phoneStore = LocalStore.memory();
    final phone = AppController(
      store: phoneStore,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    final phoneSync = CloudSync(client: client, store: phoneStore);
    addTearDown(() async {
      desktop.dispose();
      phone.dispose();
      await phoneSync.close();
      await phoneStore.close();
    });
    await desktop.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:example.com'],
        dailyMinutes: 30,
        focusBlock: true,
      ),
    );
    await desktop.setTimezone('America/New_York');
    await desktop.startSession(const Duration(minutes: 25), SessionPhase.focus);
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();
    await phone.initialize(initialTimezone: 'Asia/Tokyo', poll: false);
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await phone.reloadSharedState();
    expect(phone.session!.id, desktop.session!.id);
    expect(phone.timezone, 'America/New_York');
    expect(phone.rules.single.name, 'Video');
    // A rule new to a device blocks while focusing there, as when made there.
    expect(phone.rules.single.focusBlock, isTrue);
    expect(desktop.rules.single.focusBlock, isTrue);
    // Each device still chooses for itself: off here stays off here.
    await phone.saveRule(
      ActivityRule.fromJson({
        ...phone.rules.single.toJson(),
        'focus_block': false,
      }),
    );
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();
    expect(phone.rules.single.focusBlock, isFalse);
    expect(desktop.rules.single.focusBlock, isTrue);
    expect(phoneSync.conflicts, isEmpty);
    clock = clock.add(const Duration(minutes: 5));
    await phone.endSession();
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();
    expect(desktop.session!.end, clock);
    expect(desktop.focusedToday, const Duration(minutes: 5));
  });

  test('signing in with local rules adds only what the account lacks, and its settings win quietly', () async {
    var clock = since.add(const Duration(hours: 10));
    final desktop = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    await desktop.initialize(poll: false);
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final phoneStore = LocalStore.memory();
    final phone = AppController(
      store: phoneStore,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    final phoneSync = CloudSync(client: client, store: phoneStore);
    addTearDown(() async {
      desktop.dispose();
      phone.dispose();
      await phoneSync.close();
      await phoneStore.close();
    });
    ScheduleWindow hours(int from, int to) => ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5],
      startMinute: from * 60,
      endMinute: to * 60,
    );
    await desktop.addStarterRule('YouTube', {'web:youtube.com'}, 30);
    await desktop.setFocusHours(
      [hours(8, 16)],
      events: [LockEvent(date: '2099-01-10', startMinute: 1320, endMinute: 60)],
      skips: [
        ScheduleSkip(date: '2099-01-05', startMinute: 480, endMinute: 960),
      ],
    );
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();

    // The phone was set up without an account first.
    await phone.initialize(poll: false);
    await phone.addStarterRule('YouTube', {'web:youtube.com'}, 60);
    await phone.addStarterRule('Reddit', {'web:reddit.com'}, 15);
    await phone.setFocusHours([hours(9, 17)]);
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await phone.reloadSharedState();
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();

    for (final device in [phone, desktop]) {
      expect(
        device.rules.map((r) => (r.name, r.dailyMinutes)),
        unorderedEquals([('YouTube', 30), ('Reddit', 15)]),
      );
      expect(device.focusHours.single.startMinute, 8 * 60);
      expect(device.lockSchedule.events.single.date, '2099-01-10');
      expect(device.lockSchedule.skips.single.date, '2099-01-05');
    }
    expect(phoneSync.conflicts, isEmpty);

    // Later edits on a signed-in device are real edits again.
    await phone.addStarterRule('X', {'web:x.com'}, 10);
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await phone.reloadSharedState();
    expect(phone.rules.map((r) => r.name), contains('X'));
  });

  test(
    'shared state downloads use revision keysets beyond the server row limit',
    () async {
      for (var i = 1; i <= 513; i++) {
        server.sharedRows.add({
          'kind': 'rule',
          'id': 'r$i',
          'revision': i,
          'value': {
            'id': 'r$i',
            'name': 'Rule $i',
            'sources': ['web:example.com'],
            'daily_minutes': null,
            'schedules': [],
          },
        });
      }
      server.sharedRevision = 513;
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(await store.rules(), hasLength(513));
      expect(server.sharedDownloads, 2);
      expect(await store.setting('shared_cursor'), '514');
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(server.sharedDownloads, 3);
    },
  );

  test(
    'a stale offline edit is preserved for explicit review across HTTP sync',
    () async {
      final shared = SharedState(store);
      final value = {
        'id': 'video',
        'name': 'Offline edit',
        'sources': ['web:example.com'],
        'daily_minutes': 30,
        'schedules': [],
      };
      server.sharedRows.add({
        'kind': 'rule',
        'id': 'video',
        'revision': 1,
        'value': {...value, 'name': 'Confirmed edit'},
      });
      server.sharedRevision = 1;
      await shared.queue('rule', 'video', value);
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect((await store.rules()).single.name, 'Confirmed edit');
      final conflict = sync.conflicts.single;
      expect(conflict.change.value!['name'], 'Offline edit');
      expect(conflict.confirmedValue!['name'], 'Confirmed edit');
      await sync.resolveConflict(
        conflict.change.mutationId,
        retry: true,
        baseRevision: conflict.confirmedRevision,
      );
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      expect(sync.conflicts, isEmpty);
      expect(
        server.sharedRows.singleWhere(
          (r) => r['kind'] == 'rule',
        )['value']['name'],
        'Offline edit',
      );
    },
  );

  test(
    'a different account cannot upload the first account local history',
    () async {
      await store.putUsage(interval('owned'));
      await sync.synchronize(
        deviceId: 'desktop',
        platform: 'Windows',
        since: since,
      );
      await client.auth.signOut();
      await client.auth.signInWithPassword(
        email: 'other@example.test',
        password: 'test-password-only',
      );
      final previousUploads = server.uploads;
      await expectLater(
        sync.synchronize(
          deviceId: 'desktop',
          platform: 'Windows',
          since: since,
        ),
        throwsStateError,
      );
      expect(server.uploads, previousUploads);
      expect(sync.lastError, contains('different account'));
    },
  );

  test('earned time follows the account, and a device joining with its own '
      "choice takes the account's", () async {
    final clock = since.add(const Duration(hours: 10));
    final desktop = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    await desktop.initialize(poll: false);
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final phoneStore = LocalStore.memory();
    final phone = AppController(
      store: phoneStore,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    final phoneSync = CloudSync(client: client, store: phoneStore);
    addTearDown(() async {
      desktop.dispose();
      phone.dispose();
      await phoneSync.close();
      await phoneStore.close();
    });
    await desktop.setEarnedTime(enabled: true, focusMinutes: 10);
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    expect(server.earnedTime, containsPair('focus_minutes', 10));
    await phone.initialize(poll: false);
    // Chosen before this phone signed in: the account's choice wins.
    await phone.setEarnedTime(enabled: false, focusMinutes: 3);
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await phone.reloadSharedState();
    expect(phone.earnedTimeEnabled, isTrue);
    expect(phone.focusPerEarnedMinute, 10);
    // Changed after joining, it reaches the desktop.
    await phone.setEarnedTime(enabled: false, focusMinutes: 10);
    await phoneSync.synchronize(
      deviceId: phone.deviceId,
      platform: 'Android',
      since: since,
    );
    await sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    await desktop.reloadSharedState();
    expect(desktop.earnedTimeEnabled, isFalse);
    expect(desktop.focusPerEarnedMinute, 10);
  });

  group('an edit of earned time made', () {
    late AppController desktop;
    late AppController phone;
    late CloudSync phoneSync;

    setUp(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final phoneStore = LocalStore.memory();
      phoneSync = CloudSync(client: client, store: phoneStore);
      desktop = AppController(store: store, tracker: NativeTracker());
      phone = AppController(store: phoneStore, tracker: NativeTracker());
      await desktop.initialize(poll: false);
      await phone.initialize(poll: false);
      addTearDown(() async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning;
        desktop.dispose();
        phone.dispose();
        await phoneSync.close();
        await phoneStore.close();
      });
    });

    Future<void> synced(AppController c) async {
      await (c == phone ? phoneSync : sync).synchronize(
        deviceId: c.deviceId,
        platform: c == phone ? 'Android' : 'Windows',
        since: since,
      );
      await c.reloadSharedState();
    }

    test('before joining an account that never saved it loses to its default, '
        'so strict mode still holds', () async {
      await desktop.setStrictMode(true);
      await synced(desktop);
      expect(server.earnedTime, isNull);

      await phone.setEarnedTime(enabled: false, focusMinutes: 1);
      await synced(phone);
      expect(server.earnedUploads, isEmpty);
      expect(server.earnedTime, isNull);
      expect(phone.strictMode, isTrue);
      expect(phone.earnedTimeEnabled, isTrue);
      expect(phone.focusPerEarnedMinute, desktop.focusPerEarnedMinute);
      await synced(phone);
      await synced(desktop);
      expect(server.earnedUploads, isEmpty);
      expect(desktop.earnedTimeEnabled, isTrue);

      // Once it joined, its changes count.
      await phone.setEarnedTime(enabled: true, focusMinutes: 9);
      await synced(phone);
      expect(server.earnedExpected, ['-infinity']);
      await synced(desktop);
      expect(desktop.focusPerEarnedMinute, 9);
    });

    test('while it joins such an account loses too', () async {
      await synced(desktop);
      server.devicesArrived = Completer<void>();
      server.devicesGate = Completer<void>();
      await phone.setEarnedTime(enabled: false, focusMinutes: 1);
      final joining = synced(phone);
      await server.devicesArrived!.future;
      await phone.setEarnedTime(enabled: false, focusMinutes: 2);
      server.devicesGate!.complete();
      await joining;
      await synced(phone);
      expect(server.earnedUploads, isEmpty);
      expect(phone.earnedTimeEnabled, isTrue);
    });

    test('on the first device of an account is saved', () async {
      await desktop.setEarnedTime(enabled: false, focusMinutes: 3);
      await synced(desktop);
      expect(server.earnedTime, containsPair('enabled', false));
      expect(desktop.earnedTimeEnabled, isFalse);
    });

    test('offline loses to a newer one from another device', () async {
      await desktop.setEarnedTime(enabled: true, focusMinutes: 5);
      await synced(desktop);
      await synced(phone);
      await desktop.setEarnedTime(enabled: false, focusMinutes: 5);
      await phone.setEarnedTime(enabled: true, focusMinutes: 20);
      await synced(phone);
      final saved = Map.of(server.earnedTime!);
      await synced(desktop);
      expect(server.earnedTime, saved);
      expect(desktop.earnedTimeEnabled, isTrue);
      expect(desktop.focusPerEarnedMinute, 20);
      expect(await store.setting('earned_time_pending'), 'false');
      // The next one is made over what it now knows.
      await desktop.setEarnedTime(enabled: true, focusMinutes: 30);
      await synced(desktop);
      expect(server.earnedExpected.last, saved['updated_at']);
      expect(server.earnedTime, containsPair('focus_minutes', 30));
    });

    test('offline loses to the first one the account ever saved', () async {
      await synced(desktop);
      await synced(phone);
      await desktop.setEarnedTime(enabled: false, focusMinutes: 5);
      await phone.setEarnedTime(enabled: true, focusMinutes: 20);
      await synced(phone);
      await synced(desktop);
      expect(server.earnedTime, containsPair('enabled', true));
      expect(desktop.earnedTimeEnabled, isTrue);
      expect(desktop.focusPerEarnedMinute, 20);
    });

    test('offline loses to one saved just before its own upload', () async {
      await desktop.setEarnedTime(enabled: true, focusMinutes: 5);
      await synced(desktop);
      await desktop.setEarnedTime(enabled: false, focusMinutes: 5);
      server.beforeEarnedSave = () => server.earnedTime = {
        ...server.earnedTime!,
        'focus_minutes': 20,
        'updated_at': '2026-11-10T12:00:00+00:00',
      };
      await synced(desktop);
      expect(server.earnedTime, containsPair('enabled', true));
      expect(desktop.earnedTimeEnabled, isTrue);
      expect(desktop.focusPerEarnedMinute, 20);
    });

    test('in version 1.23.0 and never sent loses to the account', () async {
      await desktop.setEarnedTime(enabled: true, focusMinutes: 5);
      await synced(desktop);
      await desktop.setEarnedTime(enabled: false, focusMinutes: 5);
      // That version did not keep what it last saw.
      await store.saveSetting('earned_time_seen', '');
      await synced(desktop);
      expect(server.earnedTime, containsPair('enabled', true));
      expect(desktop.earnedTimeEnabled, isTrue);
    });
  });

  test('the server sets when earned time was turned on, and every device '
      'takes it', () async {
    var clock = since.add(const Duration(hours: 10));
    final desktop = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    await desktop.initialize(poll: false);
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
    );
    final phoneStore = LocalStore.memory();
    final phone = AppController(
      store: phoneStore,
      tracker: NativeTracker(),
      clock: () => clock,
    );
    final phoneSync = CloudSync(client: client, store: phoneStore);
    addTearDown(() async {
      desktop.dispose();
      phone.dispose();
      await phoneSync.close();
      await phoneStore.close();
    });
    Future<void> syncDesktop() async {
      await sync.synchronize(
        deviceId: desktop.deviceId,
        platform: 'Windows',
        since: since,
      );
      await desktop.reloadSharedState();
    }

    Future<void> syncPhone() async {
      await phoneSync.synchronize(
        deviceId: phone.deviceId,
        platform: 'Android',
        since: since,
      );
      await phone.reloadSharedState();
    }

    await desktop.setEarnedTime(enabled: false, focusMinutes: 5);
    await desktop.setEarnedTime(enabled: true, focusMinutes: 5);
    expect(desktop.earnedTimeEnabledAt, isNull);
    await syncDesktop();
    expect(server.earnedUploads.last.containsKey('enabled_at'), isFalse);
    final serverAt = DateTime.utc(2026, 11, 10, 10, 1);
    expect(
      server.earnedTime,
      containsPair('enabled_at', '2026-11-10T10:01:00.000Z'),
    );
    // The upload's own sync adopts the server's enabled_at immediately.
    expect(desktop.earnedTimeEnabledAt, serverAt);
    // A device joining takes it with the rest of the account's setting.
    await phone.initialize(poll: false);
    await phone.setEarnedTime(enabled: false, focusMinutes: 3);
    await syncPhone();
    expect(phone.earnedTimeEnabled, isTrue);
    expect(phone.earnedTimeEnabledAt, serverAt);
    // A rate change sends no start and keeps the server's.
    server.earnedClock = DateTime.utc(2026, 11, 10, 11);
    await phone.setEarnedTime(enabled: true, focusMinutes: 10);
    expect(phone.earnedTimeEnabledAt, serverAt);
    await syncPhone();
    expect(server.earnedUploads.last.containsKey('enabled_at'), isFalse);
    await syncPhone();
    await syncDesktop();
    expect(phone.earnedTimeEnabledAt, serverAt);
    expect(desktop.earnedTimeEnabledAt, serverAt);
    expect(desktop.focusPerEarnedMinute, 10);
    // Turned off and on again the next day, every device takes the new start.
    await phone.setEarnedTime(enabled: false, focusMinutes: 10);
    expect(phone.earnedTimeEnabledAt, isNull);
    await syncPhone();
    await syncDesktop();
    expect(desktop.earnedTimeEnabledAt, isNull);
    clock = clock.add(const Duration(days: 1));
    server.earnedClock = DateTime.utc(2026, 11, 11, 11);
    await desktop.setEarnedTime(enabled: true, focusMinutes: 10);
    expect(desktop.earnedTimeEnabledAt, clock);
    await syncDesktop();
    await syncDesktop();
    await syncPhone();
    expect(desktop.earnedTimeEnabledAt, DateTime.utc(2026, 11, 11, 11));
    expect(phone.earnedTimeEnabledAt, DateTime.utc(2026, 11, 11, 11));
    // A row with no start, from before the server kept one, counts all day.
    server.earnedTime!.remove('enabled_at');
    await syncPhone();
    expect(phone.earnedTimeEnabled, isTrue);
    expect(phone.earnedTimeEnabledAt, isNull);
  });

  group('earned time off and on again gives no minutes back:', () {
    // 21 minutes earned; 19 used from 9:00 and 1 from 8:00.
    late DateTime clock;
    late LocalStore phoneStore;
    late CloudSync phoneSync;
    late AppController desktop;
    late AppController phone;

    setUp(() async {
      clock = DateTime.utc(2026, 11, 10, 10);
      deviceClock = () => clock;
      server
        ..clock = (() => clock)
        ..earnedClock = clock
        ..sharedRows.add({
          'kind': 'setting',
          'id': 'timezone',
          'revision': ++server.sharedRevision,
          'value': {'timezone': 'Asia/Jakarta'},
        });
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      phoneStore = LocalStore.memory();
      phoneSync = CloudSync(
        client: client,
        store: phoneStore,
        clock: () => clock,
      );
      AppController app(LocalStore store) => AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      desktop = app(store);
      phone = app(phoneStore);
      addTearDown(() async {
        desktop.dispose();
        phone.dispose();
        await phoneSync.close();
        await phoneStore.close();
      });
      for (final (c, s) in [(desktop, store), (phone, phoneStore)]) {
        await s.saveRules([
          ActivityRule(
            id: 'video',
            name: 'Video',
            sources: ['web:youtube.com'],
            focusBlock: false,
            dailyMinutes: 600,
          ),
        ]);
        await c.initialize(poll: false);
      }
    });

    void at(int hour, [int minute = 0, int day = 10]) =>
        server.earnedClock = clock = DateTime.utc(2026, 11, day, hour, minute);

    Future<void> synced(AppController c) async {
      await (c == phone ? phoneSync : sync).synchronize(
        deviceId: c.deviceId,
        platform: c == phone ? 'Android' : 'Windows',
        since: since,
      );
      await c.reloadSharedState();
    }

    Future<void> turn(AppController c, bool on) =>
        c.setEarnedTime(enabled: on, focusMinutes: 5);

    int left(AppController c) {
      c.rules = [
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          focusBlock: false,
          dailyMinutes: 600,
        ),
      ];
      c.usage = [
        interval('morning', source: 'web:youtube.com', minutes: 1, hour: 8),
        interval('later', source: 'web:youtube.com', minutes: 19, hour: 9),
      ];
      c.history = [
        FocusSession(
          id: 'focus',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 11, 10, 1),
          end: DateTime.utc(2026, 11, 10, 2, 45),
        ),
      ];
      return c.earnedLeft;
    }

    void accountOnSince(String? start) => server.earnedTime = {
      'user_id': _owner,
      'enabled': true,
      'focus_minutes': 5,
      'enabled_at': start,
      if (server.earnedKeepsStart) ...{
        'turned_off_at': null,
        'kept_start': null,
      },
    };
    final start = DateTime.utc(2026, 11, 10, 8, 30);

    test('off on one device and on on the other, twice', () async {
      accountOnSince(start.toIso8601String());
      await synced(desktop);
      await synced(phone);
      expect(left(desktop), 2);
      for (final (off, on, minute) in [
        (desktop, phone, 10),
        (phone, desktop, 20),
      ]) {
        at(10, minute);
        await turn(off, false);
        await synced(off);
        await synced(on);
        expect(on.earnedTimeEnabled, isFalse);
        at(10, minute + 5);
        await turn(on, true);
        expect(left(on), 2, reason: 'before the sync');
        await synced(on);
        await synced(off);
        for (final c in [on, off]) {
          expect(c.earnedTimeEnabledAt, start);
          expect(left(c), 2);
        }
      }
    });

    test('the other device takes when it was turned off from the account, '
        'also across midnight in Jakarta', () async {
      accountOnSince(null);
      await synced(desktop);
      await synced(phone);
      at(16, 55);
      await turn(desktop, false);
      await synced(desktop);
      // The phone hears of it only after midnight.
      at(17, 5);
      await synced(phone);
      await turn(phone, true);
      expect(phone.earnedTimeEnabledAt, clock);
      await synced(phone);
      await synced(desktop);
      expect(phone.earnedTimeEnabledAt, clock);
      expect(desktop.earnedTimeEnabledAt, clock);
    });

    test('off and on before any sync leaves the account as it was', () async {
      accountOnSince(start.toIso8601String());
      await synced(desktop);
      await turn(desktop, false);
      at(10, 5);
      await turn(desktop, true);
      expect(left(desktop), 2);
      await synced(desktop);
      expect(server.earnedTime!['enabled_at'], start.toIso8601String());
      expect(desktop.earnedTimeEnabledAt, start);
      expect(left(desktop), 2);
    });

    test('in an account that never saved the setting', () async {
      await synced(desktop);
      expect(server.earnedTime, isNull);
      expect(left(desktop), 1);
      await turn(desktop, false);
      await turn(desktop, true);
      expect(left(desktop), 1);
      // The part that turns it on fails: it stays pending and goes up next.
      server.failEarnedOn = true;
      await expectLater(synced(desktop), throwsA(isA<PostgrestException>()));
      expect(await store.setting('earned_time_pending'), 'true');
      expect(server.earnedTime, isNull, reason: 'Other devices see no step.');
      server.failEarnedOn = false;
      await synced(desktop);
      expect(server.earnedTime, containsPair('enabled', true));
      expect(desktop.earnedTimeEnabled, isTrue);
      expect(left(desktop), 1);
      await synced(phone);
      expect(left(phone), 1);
    });

    test('synced off first, in an account that never saved it', () async {
      await synced(desktop);
      await turn(desktop, false);
      await synced(desktop);
      await synced(phone);
      await turn(phone, true);
      expect(left(phone), 1);
      await synced(phone);
      await synced(desktop);
      expect(left(phone), 1);
      expect(left(desktop), 1);
    });

    test('a server that does not remember it still syncs, and each device '
        'uses its own memory until then', () async {
      server.earnedKeepsStart = false;
      accountOnSince(start.toIso8601String());
      await synced(desktop);
      await synced(phone);
      await turn(desktop, false);
      await synced(desktop);
      await synced(phone);
      for (final c in [desktop, phone]) {
        await turn(c, true);
        expect(c.earnedTimeEnabledAt, start);
        expect(left(c), 2);
      }
      await synced(phone);
      await synced(desktop);
      expect(phone.earnedTimeEnabled, isTrue);
      expect(phone.earnedTimeEnabledAt, desktop.earnedTimeEnabledAt);
    });

    test('unreadable values from the server break nothing', () async {
      accountOnSince(null);
      await synced(desktop);
      server.earnedTime = {
        'user_id': _owner,
        'enabled': false,
        'focus_minutes': 5,
        'enabled_at': null,
        'turned_off_at': 'soon',
        'kept_start': 7,
      };
      await synced(desktop);
      expect(desktop.earnedTimeEnabled, isFalse);
      await turn(desktop, true);
      expect(desktop.earnedTimeEnabledAt, isNull);
    });
  });

  // Source: "for the devices there should be option to like revoke".
  test('removing another device hides it, and the removed device signs out '
      'on its next sync', () async {
    await sync.synchronize(deviceId: 'desktop', platform: 'Windows', since: since);
    expect(sync.devices.map((d) => d['id']), ['phone']);
    await sync.revokeDevice('phone');
    expect(server.revoked, {'phone'});
    expect(sync.devices, isEmpty);
    await sync.synchronize(deviceId: 'desktop', platform: 'Windows', since: since);
    expect(sync.devices, isEmpty, reason: 'a removed device stays hidden');
    final uploadsBefore = server.uploads;
    await store.putUsage(interval('from-phone', device: 'phone'));
    await sync.synchronize(deviceId: 'phone', platform: 'Android', since: since);
    expect(sync.removed, isTrue);
    expect(client.auth.currentUser, isNull);
    expect(server.uploads, uploadsBefore, reason: 'nothing more is uploaded');
  });

  test('a study period saved later during its upload keeps its later end '
      'and uploads it next', () async {
    final start = DateTime.now().toUtc().subtract(const Duration(minutes: 30));
    StudyPeriod period(int minutes) => StudyPeriod(
      id: 'running',
      deviceId: 'desktop',
      source: 'web:youtube.com',
      start: start,
      end: start.add(Duration(minutes: minutes)),
    );
    await store.putStudyPeriods([period(5)]);
    server.studyArrived = Completer<void>();
    server.studyGate = Completer<void>();
    final first = sync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    await server.studyArrived!.future.timeout(const Duration(seconds: 5));
    await store.putStudyPeriods([period(10)]);
    server.studyGate!.complete();
    await first;
    expect((await store.studyPeriods()).single.end, period(10).end);
    expect((await store.studyPeriods(pendingOnly: true)).single.id, 'running');
    server.studyArrived = null;
    server.studyGate = null;
    await sync.synchronize(deviceId: 'desktop', platform: 'Windows', since: since);
    expect(
      DateTime.parse(server.studies.single['ended_at'] as String),
      period(10).end,
    );
    expect(await store.studyPeriods(pendingOnly: true), isEmpty);
    expect((await store.studyPeriods()).single.end, period(10).end);
  });

  test('a refused device registration that is not a removal stays an error',
      () async {
    server.refuseDevices = true;
    await store.putUsage(interval('from-phone', device: 'phone'));
    await expectLater(
      sync.synchronize(deviceId: 'phone', platform: 'Android', since: since),
      throwsA(isA<PostgrestException>().having((e) => e.code, 'code', '42501')),
    );
    expect(sync.removed, isFalse);
    expect(client.auth.currentUser, isNotNull);
    expect(server.uploads, 0);
  });

  for (final (code, deleted) in [
    ('user_not_found', true),
    ('session_not_found', false),
  ]) {
    test('a sign-in that ended elsewhere ($code) signs out here at the next '
        'sync', () async {
      server
        ..refuseDevices = true
        ..endedSession = code;
      await store.putUsage(interval('from-phone', device: 'phone'));
      await sync.synchronize(
        deviceId: 'phone',
        platform: 'Android',
        since: since,
      );
      expect(client.auth.currentUser, isNull);
      expect(sync.accountDeleted, deleted);
      expect(sync.removed, isFalse);
      expect(sync.lastError, isNull);
      expect(server.uploads, 0);
      expect(await store.usage(pendingOnly: true), hasLength(1));
    });
  }

  test(
    'partial sync failure still reloads shared state committed to SQLite',
    () async {
      server.sharedRows.add({
        'kind': 'setting',
        'id': 'strict_mode',
        'revision': ++server.sharedRevision,
        'value': {'enabled': true},
      });
      await store.putUsage(interval('pending-usage'));
      server.failUploads = true;
      final controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      addTearDown(controller.dispose);
      final reloaded = Completer<void>();
      await sync.startAutomatic(
        deviceId: 'desktop',
        platform: 'Windows',
        since: () => since,
        onDownloaded: () async {
          await controller.reloadSharedState();
          if (!reloaded.isCompleted) reloaded.complete();
        },
      );
      await reloaded.future.timeout(const Duration(seconds: 5));
      expect(controller.strictMode, isTrue);
      expect(sync.lastError, isNotNull);
    },
  );

  test(
    'a local earned-time edit during first sync stays pending and uploads next',
    () async {
      final controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      addTearDown(controller.dispose);
      await controller.setEarnedTime(enabled: true, focusMinutes: 8);
      server.earnedArrived = Completer<void>();
      server.earnedGate = Completer<void>();
      final firstSync = sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: since,
      );
      await server.earnedArrived!.future.timeout(const Duration(seconds: 5));
      // Edit again while the first upload is in flight.
      await controller.setEarnedTime(enabled: false, focusMinutes: 12);
      server.earnedGate!.complete();
      await firstSync;
      expect(await store.setting('earned_time_pending'), 'true');
      expect(await store.setting('earned_time_synced'), 'true');
      // Next sync uploads the newer local edit instead of clobbering it.
      server.earnedArrived = null;
      server.earnedGate = null;
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: since,
      );
      expect(server.earnedTime, containsPair('enabled', false));
      expect(server.earnedTime, containsPair('focus_minutes', 12));
    },
  );

  test(
    'deleteRule uses the authoritative SQLite revision when in-memory cache is stale',
    () async {
      final controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      addTearDown(controller.dispose);
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: since,
      );
      // Do NOT call reloadSharedState(): controller._ruleRevisions still has 0,
      // while SQLite sync_entities has revision 1.
      expect(controller.ruleRevision('games'), 0);
      await controller.deleteRule('games');
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: since,
      );
      expect(sync.conflicts, isEmpty);
      expect(
        server.sharedRows.singleWhere((r) => r['id'] == 'games')['value'],
        isNull,
      );
    },
  );
  group('a session started just after ending the last one', () {
    // The server judges focus by the real clock, so these run just behind it.
    late DateTime clock;
    late AppController desktop;
    setUp(() async {
      server.focusRules = true;
      clock = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
      deviceClock = () => clock;
      desktop = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      await desktop.initialize(poll: false);
      addTearDown(desktop.dispose);
    });
    Future<void> syncDesktop() => sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    Map<String, dynamic> sharedFocus() => Map<String, dynamic>.from(
      server.sharedRows.singleWhere((r) => r['kind'] == 'focus')['value']
          as Map,
    );
    Future<List<Object>> focusOutbox() async => (await store
        .customSelect("SELECT 1 FROM sync_outbox WHERE kind='focus'")
        .get());

    test('keeps running and becomes the shared session', () async {
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      final rest = desktop.session!;
      await syncDesktop();
      clock = clock.add(const Duration(seconds: 2));
      await desktop.endSession();
      final endedAt = clock;
      clock = clock.add(const Duration(seconds: 4));
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final focus = desktop.session!;
      await syncDesktop();
      await desktop.reloadSharedState();

      expect(sharedFocus()['id'], focus.id);
      expect(desktop.session!.id, focus.id);
      expect(desktop.session!.end, focus.end);
      expect(desktop.session!.running(clock), isTrue);
      expect(sync.notice ?? '', isEmpty);
      expect(await focusOutbox(), isEmpty);
      final restRow = server.sharedRows.singleWhere(
        (r) => r['kind'] == 'session' && r['id'] == rest.id,
      );
      expect(
        DateTime.parse((restRow['value'] as Map)['ended_at'] as String),
        endedAt,
      );
    });

    test('a lost answer to the unsent end is replayed, and the new session '
        'survives', () async {
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      await syncDesktop();
      clock = clock.add(const Duration(seconds: 2));
      await desktop.endSession();
      clock = clock.add(const Duration(seconds: 4));
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final focus = desktop.session!;
      server.loseSharedAcks = 1;
      await expectLater(syncDesktop(), throwsA(anything));
      expect(server.loseSharedAcks, 0);
      await syncDesktop();
      await desktop.reloadSharedState();

      expect(sharedFocus()['id'], focus.id);
      expect(desktop.session!.id, focus.id);
      expect(desktop.session!.end, focus.end);
      expect(desktop.session!.running(clock), isTrue);
      expect(sync.notice ?? '', isEmpty);
      expect(await focusOutbox(), isEmpty);
    });

    test('a resume right after a pause keeps running', () async {
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final root = desktop.session!.id;
      await syncDesktop();
      clock = clock.add(const Duration(seconds: 2));
      await desktop.pauseSession();
      clock = clock.add(const Duration(seconds: 2));
      await desktop.resumeSession();
      final resumed = desktop.session!;
      expect(resumed.id, startsWith('$root+'));
      await syncDesktop();
      await desktop.reloadSharedState();

      expect(sharedFocus()['id'], resumed.id);
      expect(desktop.session!.id, resumed.id);
      expect(desktop.session!.end, resumed.end);
      expect(desktop.pausedFocus, isNull);
      expect(sync.notice ?? '', isEmpty);
      expect(await focusOutbox(), isEmpty);
    });

    test(
      'a device that never ended the shared session cannot take it over',
      () async {
        final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
        );
        final phoneStore = LocalStore.memory();
        final phone = AppController(
          store: phoneStore,
          tracker: NativeTracker(),
          clock: () => clock,
        );
        final phoneSync = CloudSync(client: client, store: phoneStore);
        addTearDown(() async {
          phone.dispose();
          await phoneSync.close();
          await phoneStore.close();
        });
        await phone.initialize(poll: false);
        await phone.startSession(const Duration(minutes: 5), SessionPhase.rest);
        final rest = phone.session!;
        await phoneSync.synchronize(
          deviceId: phone.deviceId,
          platform: 'Android',
          since: since,
        );
        await syncDesktop();
        await desktop.reloadSharedState();
        expect(desktop.session!.id, rest.id);
        // This device's clock runs ahead: it thinks the break is already over.
        clock = clock.add(const Duration(minutes: 5, seconds: 30));
        expect(desktop.session!.running(clock), isFalse);
        await desktop.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        await syncDesktop();
        await desktop.reloadSharedState();

        expect(sharedFocus()['id'], rest.id);
        expect(DateTime.parse(sharedFocus()['ended_at'] as String), rest.end);
        expect(desktop.session!.id, rest.id);
        expect(sync.notice, contains('another device'));
        expect(await focusOutbox(), isEmpty);
        expect(
          server.sharedUploads.where(
            (c) =>
                c['kind'] == 'focus' && (c['value'] as Map?)?['id'] == rest.id,
          ),
          hasLength(1),
        );
      },
    );

    test('two devices that end the same session offline at different times '
        'both sync', () async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      final phoneStore = LocalStore.memory();
      final phone = AppController(
        store: phoneStore,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      final phoneSync = CloudSync(client: client, store: phoneStore);
      addTearDown(() async {
        phone.dispose();
        await phoneSync.close();
        await phoneStore.close();
      });
      await phone.initialize(poll: false);
      Future<void> syncPhone() => phoneSync.synchronize(
        deviceId: phone.deviceId,
        platform: 'Android',
        since: since,
      );
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final shared = desktop.session!;
      await syncDesktop();
      await syncPhone();
      await phone.reloadSharedState();
      expect(phone.session!.id, shared.id);

      for (final device in [desktop, phone]) {
        clock = clock.add(const Duration(seconds: 5));
        await device.endSession();
        clock = clock.add(const Duration(seconds: 5));
        await device.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
      }
      final next = desktop.session!;
      await syncDesktop();
      await syncPhone();
      await phone.reloadSharedState();

      expect(sharedFocus()['id'], next.id);
      expect(phone.session!.id, next.id);
      expect(await phone.sharedState.pending(focusOnly: true), isEmpty);
      final ends = server.sharedUploads.where(
        (c) =>
            c['kind'] == 'focus' &&
            c['base_revision'] != 0 &&
            (c['value'] as Map)['id'] == shared.id,
      );
      expect(ends.map((c) => c['mutation_id']).toSet(), hasLength(2));
    });

    test('when the end is refused, the new session loses as before', () async {
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      final rest = desktop.session!;
      await syncDesktop();
      clock = clock.add(const Duration(seconds: 2));
      await desktop.endSession();
      clock = clock.add(const Duration(seconds: 4));
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      // Another device rewrote the shared session since this one last synced.
      final row = server.sharedRows.singleWhere((r) => r['kind'] == 'focus');
      row['revision'] = ++server.sharedRevision;
      await syncDesktop();
      await desktop.reloadSharedState();

      expect(sharedFocus()['id'], rest.id);
      expect(desktop.session!.id, rest.id);
      expect(sync.notice, contains('another device'));
      expect(await focusOutbox(), isEmpty);
      final uploads = server.sharedUploads.length;
      await syncDesktop();
      expect(
        server.sharedUploads.skip(uploads).where((c) => c['kind'] == 'focus'),
        isEmpty,
      );
    });
  });
  group('a finished session does not block the next one', () {
    late DateTime clock;
    late Duration ahead;
    late AppController desktop;
    late AppController phone;
    late CloudSync phoneSync;
    setUp(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      server.focusRules = true;
      clock = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      ahead = const Duration(seconds: 10);
      server.clock = () => clock.subtract(ahead);
      deviceClock = () => clock;
      final phoneStore = LocalStore.memory();
      phoneSync = CloudSync(
        client: client,
        store: phoneStore,
        clock: () => clock,
      );
      desktop = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      phone = AppController(
        store: phoneStore,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      await desktop.initialize(poll: false);
      await phone.initialize(poll: false);
      addTearDown(() async {
        desktop.dispose();
        phone.dispose();
        await phoneSync.close();
        await phoneStore.close();
      });
    });
    void wait(Duration time) => clock = clock.add(time);
    Future<void> syncOf(AppController device) async {
      await (device == phone ? phoneSync : sync).synchronize(
        deviceId: device.deviceId,
        platform: device == phone ? 'Android' : 'Windows',
        since: since,
      );
      await device.reloadSharedState();
    }

    Map<String, dynamic> sharedFocus() => Map<String, dynamic>.from(
      server.sharedRows.singleWhere((r) => r['kind'] == 'focus')['value']
          as Map,
    );
    Future<void> expectStays(AppController device, FocusSession next) async {
      await syncOf(device);
      expect(sharedFocus()['id'], next.id);
      expect(device.session!.id, next.id);
      expect(device.session!.end, next.end);
      expect(device.session!.running(clock), isTrue);
      expect((device == phone ? phoneSync : sync).notice ?? '', isEmpty);
      expect(await device.sharedState.pending(focusOnly: true), isEmpty);
    }

    test('a break started 3 seconds after focus ended stays', () async {
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await syncOf(desktop);
      wait(const Duration(minutes: 25, seconds: 3));
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      await expectStays(desktop, desktop.session!);
    });

    test('a session resumed 5 seconds after pausing stays running', () async {
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      wait(const Duration(minutes: 2));
      await desktop.pauseSession();
      await syncOf(desktop);
      expect(sharedFocus()['paused_left_ms'], isNotNull);
      wait(const Duration(seconds: 5));
      await desktop.resumeSession();
      await expectStays(desktop, desktop.session!);
      expect(desktop.pausedFocus, isNull);
    });

    test('a new session 5 seconds after ending one early stays', () async {
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await syncOf(desktop);
      wait(const Duration(minutes: 2));
      await desktop.endSession();
      await syncOf(desktop);
      wait(const Duration(seconds: 5));
      await desktop.startSession(
        const Duration(minutes: 50),
        SessionPhase.focus,
      );
      await expectStays(desktop, desktop.session!);
    });

    test('a device that was offline meanwhile keeps the session it starts, '
        'and the other device shows it', () async {
      ahead = Duration.zero;
      await syncOf(phone);
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      await syncOf(desktop);
      wait(const Duration(minutes: 6));
      await phone.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final next = phone.session!;
      await expectStays(phone, next);
      await syncOf(desktop);
      expect(desktop.session!.id, next.id);
      expect(desktop.session!.running(clock), isTrue);
    });

    test('a session that ended before the shared one does not replace it',
        () async {
      ahead = Duration.zero;
      await syncOf(phone);
      await phone.startSession(const Duration(minutes: 1), SessionPhase.focus);
      await desktop.startSession(const Duration(minutes: 5), SessionPhase.rest);
      final shared = desktop.session!;
      await syncOf(desktop);
      wait(const Duration(minutes: 6));
      await syncOf(phone);
      expect(sharedFocus()['id'], shared.id);
    });

    for (final (left, replaced) in [(59, true), (61, false)]) {
      test('a session with $left seconds left on another device is '
          '${replaced ? '' : 'not '}replaced by one that thinks it is over',
          () async {
        ahead = Duration.zero;
        await phone.startSession(const Duration(minutes: 5), SessionPhase.rest);
        final shared = phone.session!;
        await syncOf(phone);
        await syncOf(desktop);
        expect(desktop.session!.id, shared.id);
        ahead = Duration(seconds: left + 1);
        wait(const Duration(minutes: 5, seconds: 1));
        await desktop.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        final next = desktop.session!;
        if (replaced) {
          await expectStays(desktop, next);
        } else {
          await syncOf(desktop);
          expect(sharedFocus()['id'], shared.id);
          expect(desktop.session!.id, shared.id);
          expect(sync.notice, contains('another device'));
        }
      });
    }

    test('a session paused on another device is not replaced', () async {
      ahead = Duration.zero;
      await syncOf(phone);
      await desktop.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      wait(const Duration(minutes: 2));
      await desktop.pauseSession();
      final paused = desktop.session!;
      await syncOf(desktop);
      wait(const Duration(minutes: 5));
      await phone.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await syncOf(phone);
      expect(sharedFocus()['id'], paused.id);
      expect(sharedFocus()['paused_left_ms'], isNotNull);
      expect(phone.session!.id, paused.id);
      expect(phoneSync.notice, contains('another device'));
    });
  });

  group('a session started after ending a synced pause', () {
    late DateTime clock;
    late AppController desktop;
    late String paused;
    setUp(() async {
      server.focusRules = true;
      // Far enough behind the server's clock for a pause to run out.
      clock = DateTime.now().toUtc().subtract(const Duration(minutes: 40));
      desktop = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => clock,
      );
      await desktop.initialize(poll: false);
      addTearDown(desktop.dispose);
    });
    Future<void> syncDesktop() => sync.synchronize(
      deviceId: desktop.deviceId,
      platform: 'Windows',
      since: since,
    );
    Future<void> startFocus([Duration length = const Duration(hours: 2)]) =>
        desktop.startSession(length, SessionPhase.focus);
    void wait([Duration time = const Duration(seconds: 4)]) =>
        clock = clock.add(time);
    Map<String, dynamic> sharedFocus() => Map<String, dynamic>.from(
      server.sharedRows.singleWhere((r) => r['kind'] == 'focus')['value']
          as Map,
    );
    Future<void> pauseAndSync() async {
      await startFocus();
      wait();
      await desktop.pauseSession();
      paused = desktop.session!.id;
      await syncDesktop();
      await desktop.reloadSharedState();
      expect(sharedFocus()['paused_left_ms'], isNotNull);
      wait();
    }

    Future<void> expectShared(FocusSession next) async {
      await desktop.reloadSharedState();
      expect(sharedFocus()['id'], next.id);
      expect(sharedFocus()['paused_left_ms'], isNull);
      expect(desktop.session!.id, next.id);
      expect(desktop.session!.end, next.end);
      expect(desktop.session!.running(clock), isTrue);
      expect(desktop.pausedFocus, isNull);
      expect(sync.notice ?? '', isEmpty);
      expect(await desktop.sharedState.pending(focusOnly: true), isEmpty);
    }

    test('keeps running when the pause was ended by hand', () async {
      await pauseAndSync();
      await desktop.endSession();
      wait();
      await startFocus();
      final next = desktop.session!;
      await syncDesktop();
      await expectShared(next);
    });

    test('keeps running when the pause ended by itself', () async {
      await pauseAndSync();
      wait(AppController.pauseLimit);
      await desktop.refresh();
      expect(desktop.pausedFocus, isNull);
      await startFocus();
      final next = desktop.session!;
      await syncDesktop();
      await expectShared(next);
    });

    test('keeps running when the pause was resumed and ended', () async {
      await pauseAndSync();
      await desktop.resumeSession();
      final resumed = desktop.session!.id;
      wait();
      await desktop.endSession();
      wait();
      await startFocus();
      final next = desktop.session!;
      await syncDesktop();
      await expectShared(next);
      expect(
        server.sharedRows
            .where((r) => r['kind'] == 'session')
            .map((r) => r['id']),
        containsAll([paused, resumed, next.id]),
      );
    });

    test('keeps running after more pauses before the next sync', () async {
      await pauseAndSync();
      await desktop.endSession();
      wait();
      await startFocus();
      wait();
      await desktop.pauseSession();
      wait();
      await desktop.endSession();
      wait();
      await startFocus();
      final next = desktop.session!;
      await syncDesktop();
      await expectShared(next);
    });

    test('keeps running when the answer to the end is lost', () async {
      await pauseAndSync();
      await desktop.endSession();
      wait();
      await startFocus();
      final next = desktop.session!;
      server.loseSharedAcks = 1;
      await expectLater(syncDesktop(), throwsA(anything));
      expect(server.loseSharedAcks, 0);
      expect(sharedFocus()['id'], paused);
      expect(sharedFocus()['paused_left_ms'], isNull);
      await syncDesktop();
      await expectShared(next);
      expect(
        server.sharedUploads.where(
          (c) =>
              c['kind'] == 'focus' &&
              (c['value'] as Map)['id'] == paused &&
              !(c['value'] as Map).containsKey('paused_left_ms'),
        ),
        hasLength(1),
      );
    });

    test('loses when another device changed the shared session', () async {
      await pauseAndSync();
      await desktop.endSession();
      wait();
      await startFocus();
      // Resumed elsewhere since this device last synced.
      final row = server.sharedRows.singleWhere((r) => r['kind'] == 'focus');
      row['revision'] = ++server.sharedRevision;
      row['value'] = FocusSession(
        id: '$paused+phone',
        phase: SessionPhase.focus,
        start: clock,
        end: clock.add(const Duration(hours: 2)),
      ).toJson();
      wait();
      await syncDesktop();
      await desktop.reloadSharedState();
      expect(sharedFocus()['id'], '$paused+phone');
      expect(desktop.session!.id, '$paused+phone');
      expect(sync.notice, contains('another device'));
      expect(await desktop.sharedState.pending(focusOnly: true), isEmpty);
    });

    test('cannot replace a pause this device never settled', () async {
      final elsewhere = FocusSession(
        id: 'phone',
        phase: SessionPhase.focus,
        start: clock.subtract(const Duration(minutes: 5)),
        end: clock.subtract(const Duration(minutes: 1)),
      );
      server.sharedRows.add({
        'kind': 'focus',
        'id': 'active',
        'revision': ++server.sharedRevision,
        'value': {...elsewhere.toJson(), 'paused_left_ms': 60000},
      });
      await syncDesktop();
      // Started before the app took over what the sync brought.
      expect(desktop.pausedFocus, isNull);
      await startFocus();
      expect(await desktop.sharedState.unsentFocusEnd(), isNull);
      wait();
      await syncDesktop();
      await desktop.reloadSharedState();
      expect(sharedFocus()['id'], 'phone');
      expect(sharedFocus()['paused_left_ms'], 60000);
      expect(desktop.pausedFocus?.id, 'phone');
      expect(sync.notice, contains('another device'));
    });
  });

  group('editing a rule again before its sync has finished', () {
    late AppController controller;
    Future<void> open(WidgetTester tester) async {
      controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(controller.dispose);
      await controller.saveRule(
        ActivityRule(
          id: 'games',
          name: 'Games',
          sources: ['web:game.test'],
          dailyMinutes: 41,
        ),
      );
      tester.view.physicalSize = const Size(1120, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.tap(find.byKey(const ValueKey('nav-2')));
      await tester.pumpAndSettle();
    }

    Future<void> openEditor(WidgetTester tester) async {
      await tester.tap(find.text('Games').last);
      await tester.pumpAndSettle();
      expect(find.text('Edit rule'), findsOneWidget);
    }

    Future<void> save(WidgetTester tester, int from, int to) async {
      await tester.enterText(
        find.widgetWithText(TextFormField, '$from'),
        '$to',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save rule'));
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      expect(controller.rules.single.dailyMinutes, to);
    }

    Future<void> edit(WidgetTester tester, int from, int to) async {
      await openEditor(tester);
      await save(tester, from, to);
    }

    Future<void> syncNow() => sync.synchronize(
      deviceId: controller.deviceId,
      platform: 'Windows',
      since: since,
    );

    // Leaves a sync waiting between the rule upload and its end.
    late Future<void> running;
    Future<void> holdSync() async {
      await store.putUsage(interval('held-${server.uploads}'));
      server.uploadGate = Completer<void>();
      server.uploadArrived = Completer<void>();
      running = syncNow();
      await server.uploadArrived!.future.timeout(const Duration(seconds: 5));
    }

    Future<void> finishSync() async {
      server.uploadGate!.complete();
      await running;
      await syncNow();
      await controller.reloadSharedState();
    }

    Map<dynamic, dynamic> sharedRule() =>
        server.sharedRows.singleWhere((r) => r['kind'] == 'rule')['value']
            as Map;

    testWidgets('keeps the second edit', (tester) async {
      await open(tester);
      await tester.runAsync(holdSync);
      expect(sharedRule()['daily_minutes'], 41);
      await edit(tester, 41, 42);
      await tester.runAsync(finishSync);
      expect(sync.conflicts, isEmpty);
      expect(sharedRule()['daily_minutes'], 42);
      expect(controller.rules.single.dailyMinutes, 42);
      await tester.pumpAndSettle();

      // Again, now that the rule is known here at its confirmed revision.
      await edit(tester, 42, 43);
      await tester.runAsync(holdSync);
      await edit(tester, 43, 44);
      await edit(tester, 44, 45);
      await tester.runAsync(finishSync);
      expect(sync.conflicts, isEmpty);
      expect(sharedRule()['daily_minutes'], 45);
      expect(controller.rules.single.dailyMinutes, 45);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keeps the second edit while the first still waits', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() async {
        await syncNow();
        await controller.reloadSharedState();
      });
      await tester.pumpAndSettle();
      await edit(tester, 41, 42);
      await edit(tester, 42, 43);
      await tester.runAsync(() async {
        await syncNow();
        await controller.reloadSharedState();
      });
      expect(sync.conflicts, isEmpty);
      expect(sharedRule()['daily_minutes'], 43);
      expect(controller.rules.single.dailyMinutes, 43);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('still conflicts with a change from another device', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() async {
        await syncNow();
        await controller.reloadSharedState();
      });
      await tester.pumpAndSettle();
      await openEditor(tester);
      // It arrives here while the editor is open.
      final row = server.sharedRows.singleWhere((r) => r['kind'] == 'rule');
      row['revision'] = ++server.sharedRevision;
      row['value'] = {...row['value'] as Map, 'daily_minutes': 10};
      await tester.runAsync(syncNow);
      await save(tester, 41, 42);
      await tester.runAsync(() async {
        await syncNow();
        await controller.reloadSharedState();
      });
      expect(sharedRule()['daily_minutes'], 10);
      expect(controller.rules.single.dailyMinutes, 10);
      expect(sync.conflicts.single.change.value!['daily_minutes'], 42);
      await tester.pumpWidget(const SizedBox());
    });

    test('keeps the second of two quick limits from the browser', () async {
      controller = AppController(store: store, tracker: NativeTracker());
      await controller.initialize(poll: false);
      controller.trackingEnabled = true;
      addTearDown(controller.dispose);
      await controller.limitSite('game.test', 41);
      final id = controller.rules.single.id;
      await holdSync();
      await controller.limitSite('game.test', 42, rule: id);
      await finishSync();
      expect(sync.conflicts, isEmpty);
      expect(sharedRule()['daily_minutes'], 42);
      expect(controller.rules.single.dailyMinutes, 42);
    });
  });

  group('use counts from when an app was added, on two devices', () {
    late DateTime time;
    late AppController desktop;
    late AppController phone;
    late CloudSync phoneSync;
    var phoneAhead = Duration.zero;
    final ten = since.add(const Duration(hours: 10));
    final focus = FocusSession(
      id: 'earned',
      phase: SessionPhase.focus,
      start: since.add(const Duration(hours: 1)),
      end: since.add(const Duration(hours: 3, minutes: 30)),
    );

    setUp(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      time = ten;
      phoneAhead = Duration.zero;
      server.clock = () => time;
      deviceClock = () => time;
      DateTime phoneNow() => time.add(phoneAhead);
      final phoneStore = LocalStore.memory();
      desktop = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => time,
      );
      phone = AppController(
        store: phoneStore,
        tracker: NativeTracker(),
        clock: phoneNow,
      );
      phoneSync = CloudSync(client: client, store: phoneStore, clock: phoneNow);
      await desktop.initialize(poll: false);
      await phone.initialize(poll: false);
      addTearDown(() async {
        desktop.dispose();
        phone.dispose();
        await phoneSync.close();
        await phoneStore.close();
      });
      // 30 earned minutes on the account.
      for (final device in [desktop, phone]) {
        await device.sharedState.queue('session', focus.id, focus.toJson());
      }
    });

    Future<void> syncDesktop() async {
      await sync.synchronize(
        deviceId: desktop.deviceId,
        platform: 'Windows',
        since: since,
      );
      await desktop.reloadSharedState();
    }

    Future<void> syncPhone() async {
      await phoneSync.synchronize(
        deviceId: phone.deviceId,
        platform: 'Android',
        since: since,
      );
      await phone.reloadSharedState();
    }

    Future<void> syncBoth() async {
      await syncDesktop();
      await syncPhone();
      await syncDesktop();
    }

    Future<void> use(
      AppController device,
      String source,
      DateTime start,
      int minutes,
    ) async {
      await device.store.putUsage(
        UsageInterval(
          id: '$source-$start',
          deviceId: device.deviceId,
          source: source,
          start: start,
          end: start.add(Duration(minutes: minutes)),
        ),
      );
      await device.reloadUsage();
    }

    ActivityRule game([String name = 'Game']) => ActivityRule(
      id: 'game',
      name: name,
      sources: ['web:game.test'],
      dailyMinutes: 300,
    );
    Map<dynamic, dynamic> sharedRule() =>
        server.sharedRows.singleWhere((r) => r['kind'] == 'rule')['value']
            as Map;
    DateTime at(int hour, [int minute = 0]) =>
        since.add(Duration(hours: hour, minutes: minute));

    test('both show the same minutes left', () async {
      await use(phone, 'web:game.test', at(8), 60);
      await syncPhone();
      await desktop.saveRule(game());
      await syncBoth();
      expect(desktop.earnedLeft, 30);
      expect(phone.earnedLeft, 30);
      time = at(10, 30);
      await use(phone, 'web:game.test', at(10, 5), 7);
      await syncPhone();
      await syncBoth();
      expect(desktop.earnedLeft, 23);
      expect(phone.earnedLeft, 23);
      expect(sync.conflicts, isEmpty);
      expect(phoneSync.conflicts, isEmpty);
    });

    test('also when the app was added offline', () async {
      await use(desktop, 'web:game.test', at(8), 60);
      await syncBoth();
      // The phone adds it at 10:00 and only syncs at 12:00.
      await phone.saveRule(game());
      time = at(12);
      await use(desktop, 'web:game.test', at(11), 6);
      await use(phone, 'web:game.test', at(10, 30), 4);
      expect(phone.earnedLeft, 26);
      await syncDesktop();
      expect(desktop.earnedLeft, 30);
      await syncPhone();
      await syncBoth();
      expect(desktop.earnedLeft, 20);
      expect(phone.earnedLeft, 20);
      expect(phoneSync.conflicts, isEmpty);
    });

    test('deleted on one and made again on the other, nothing comes '
        'back', () async {
      await desktop.saveRule(game());
      await syncBoth();
      time = at(11);
      await use(desktop, 'web:game.test', at(10, 10), 19);
      await syncBoth();
      expect(phone.earnedLeft, 11);
      await desktop.deleteRule('game');
      await syncBoth();
      expect(phone.rules, isEmpty);
      time = at(11, 30);
      await phone.saveRule(
        ActivityRule(
          id: 'other',
          name: 'Other',
          sources: ['web:game.test', 'web:new.test'],
          dailyMinutes: 300,
        ),
      );
      expect(phone.earnedLeft, 11);
      await syncPhone();
      await syncBoth();
      expect(desktop.earnedLeft, 11);
      expect(phone.earnedLeft, 11);
      expect(
        (server.sharedRows.singleWhere((r) => r['id'] == 'other')['value']
            as Map)['counted_from'],
        {
          'web:game.test': ten.toIso8601String(),
          'web:new.test': time.toIso8601String(),
        },
      );
      expect(sync.conflicts, isEmpty);
      expect(phoneSync.conflicts, isEmpty);
    });

    test('an AI pass for one program of a game covers the other on '
        'both', () async {
      const client = 'windows:leagueclientux.exe';
      const match = 'windows:league of legends.exe';
      await desktop.saveRule(
        ActivityRule(
          id: 'game',
          name: 'Game',
          sources: [client, match],
          dailyMinutes: 300,
          schedules: [
            ScheduleWindow(
              weekdays: const [1, 2, 3, 4, 5, 6, 7],
              startMinute: 600,
              endMinute: 660,
            ),
          ],
        ),
      );
      desktop.askAi = ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
        required source,
        required forPass,
      }) async => (allow: true, message: 'Okay.', minutes: 10);
      await desktop.requestPass(client, name: 'League', reason: 'Cup');
      expect(desktop.restrictionForSource(match), isNull);
      time = at(10, 30);
      await use(desktop, match, at(10, 2), 12);
      await syncBoth();
      expect(server.passes.single, containsPair('source', client));
      expect(phone.usage.map((i) => i.source), contains(match));
      expect(desktop.earnedLeft, 26);
      expect(phone.earnedLeft, 26);
      expect(
        phone.ruleUsage(phone.rules.single),
        const Duration(minutes: 12),
      );
    });

    test('version 1.17.0 drops it, and both count the whole day', () async {
      await use(desktop, 'web:game.test', at(8), 12);
      await desktop.saveRule(game());
      await syncBoth();
      expect(phone.earnedLeft, 30);
      // Renamed there: the same rule without the key it does not know.
      await phone.sharedState.queue('rule', 'game', {
        ...sharedRule().cast<String, dynamic>(),
        'name': 'Renamed',
      }..remove('counted_from'));
      await syncPhone();
      await syncBoth();
      expect(sharedRule(), isNot(contains('counted_from')));
      expect(desktop.rules.single.name, 'Renamed');
      expect(desktop.earnedLeft, 18);
      expect(phone.earnedLeft, 18);
      await desktop.saveRule(
        game('Again'),
        opened: desktop.rules.single,
        baseRevision: desktop.ruleRevision('game'),
      );
      await syncBoth();
      expect(phone.rules.single.name, 'Again');
      expect(sync.conflicts, isEmpty);
      expect(phoneSync.conflicts, isEmpty);
      expect(sync.lastError, isNull);
    });

    test('a moment from a clock a day ahead becomes now for both', () async {
      await use(desktop, 'web:game.test', at(8), 12);
      phoneAhead = const Duration(days: 1);
      await phone.saveRule(game());
      await syncPhone();
      expect(
        DateTime.parse(
          (sharedRule()['counted_from'] as Map).values.single as String,
        ),
        at(34),
        reason: 'the phone keeps what fits its own clock',
      );
      await syncDesktop();
      await syncDesktop();
      phoneAhead = Duration.zero;
      await syncPhone();
      expect(sharedRule()['counted_from'], {
        'web:game.test': ten.toIso8601String(),
      });
      time = at(10, 30);
      await use(desktop, 'web:game.test', at(10, 5), 5);
      await syncBoth();
      expect(desktop.earnedLeft, 25);
      expect(phone.earnedLeft, 25);
      final uploads = server.sharedUploads.length;
      await syncBoth();
      expect(server.sharedUploads, hasLength(uploads));
      expect(sync.conflicts, isEmpty);
      expect(phoneSync.conflicts, isEmpty);
    });

    test('a slow clock does not move a right moment', () async {
      await desktop.saveRule(game());
      await syncDesktop();
      phoneAhead = const Duration(hours: -3);
      await syncPhone();
      await syncPhone();
      expect(phone.earnedLeft, 30);
      await syncDesktop();
      expect(sharedRule()['counted_from'], {
        'web:game.test': ten.toIso8601String(),
      });
      expect(await phone.sharedState.pending(), isEmpty);
    });
  });

  group("while this device's clock is fast", () {
    late DateTime time;
    late Duration ahead;
    late AppController desktop;
    DateTime deviceNow() => time.add(ahead);
    AppController openController([NativeTracker? tracker]) => AppController(
      store: store,
      tracker: tracker ?? NativeTracker(),
      clock: deviceNow,
    );
    setUp(() async {
      time = DateTime.utc(2026, 12, 1, 9);
      ahead = const Duration(hours: 1);
      server.focusRules = true;
      server.clock = () => time;
      deviceClock = deviceNow;
      desktop = openController();
      await desktop.initialize(poll: false);
      addTearDown(() => desktop.dispose());
    });
    void wait(Duration duration) => time = time.add(duration);
    Future<void> syncDesktop() async {
      await sync.synchronize(
        deviceId: desktop.deviceId,
        platform: 'Windows',
        since: since,
      );
      await desktop.reloadSharedState();
    }

    Future<void> startFocus([int minutes = 25]) =>
        desktop.startSession(Duration(minutes: minutes), SessionPhase.focus);
    Map<String, dynamic>? sharedFocus() =>
        server.sharedRows.where((r) => r['kind'] == 'focus').firstOrNull?['value']
            as Map<String, dynamic>?;
    Map<String, dynamic>? sharedSession(String id) =>
        server.sharedRows
                .where((r) => r['kind'] == 'session' && r['id'] == id)
                .firstOrNull?['value']
            as Map<String, dynamic>?;
    Iterable<Map<String, dynamic>> sent(String kind, String id) =>
        server.sharedUploads.where(
          (c) => c['kind'] == kind && (c['value'] as Map?)?['id'] == id,
        );
    Future<List<String>> waiting() async => [
      for (final change in await desktop.sharedState.pending()) change.kind,
    ];
    void fromPhone(String kind, String id, Map<String, dynamic> value) {
      server.sharedRows
        ..removeWhere((r) => r['kind'] == kind && r['id'] == id)
        ..add({
          'kind': kind,
          'id': id,
          'revision': ++server.sharedRevision,
          'value': value,
        });
    }

    ActivityRule rule(String id) =>
        ActivityRule(id: id, name: id, sources: ['web:$id.test']);
    FocusSession phoneSession(DateTime start, int minutes) => FocusSession(
      id: 'phone',
      phase: SessionPhase.focus,
      start: start,
      end: start.add(Duration(minutes: minutes)),
    );
    // What the shared session is must be what this device shows.
    Future<void> expectShared(FocusSession next) async {
      expect(sharedFocus()!['id'], next.id);
      expect(
        DateTime.parse(sharedFocus()!['started_at'] as String),
        next.start,
      );
      expect(DateTime.parse(sharedFocus()!['ended_at'] as String), next.end);
      expect(desktop.session!.id, next.id);
      expect(sync.notice ?? '', isEmpty);
      expect(await waiting(), isEmpty);
    }

    test('a new session waits, everything else syncs, and it goes up once '
        'when the server accepts it', () async {
      await syncDesktop();
      await startFocus(90);
      final session = desktop.session!;
      await desktop.saveRule(rule('games'));
      await store.putUsage(interval('used', device: desktop.deviceId));
      fromPhone('rule', 'news', SharedState.sharedRule(rule('news')));
      await syncDesktop();

      expect(sync.lastError, isNull);
      expect(sync.clockAhead, const Duration(hours: 1));
      expect(desktop.rules.map((r) => r.id), unorderedEquals(['games', 'news']));
      expect(
        server.sharedRows.where((r) => r['kind'] == 'rule').map((r) => r['id']),
        unorderedEquals(['games', 'news']),
      );
      expect(server.uploaded.single['id'], 'used');
      expect(sharedFocus(), isNull);
      expect(sharedSession(session.id), isNull);
      expect(await waiting(), unorderedEquals(['focus', 'session']));
      expect(desktop.session!.id, session.id);

      wait(const Duration(minutes: 56));
      await syncDesktop();
      await syncDesktop();
      await expectShared(session);
      expect(sent('focus', session.id), hasLength(1));
      expect(sent('session', session.id), hasLength(1));
      expect(sharedSession(session.id), session.toJson());
    });

    test('a session still goes up when the clock is corrected meanwhile, and '
        'new ones go up at once', () async {
      await startFocus();
      final session = desktop.session!;
      await syncDesktop();
      wait(const Duration(minutes: 10));
      await desktop.endSession();
      final ended = desktop.session!;
      ahead = Duration.zero;
      wait(const Duration(minutes: 2));
      await syncDesktop();
      expect(sync.clockAhead, isNull);
      expect(sync.lastError, isNull);
      expect(sharedSession(session.id), isNull);

      await startFocus();
      final next = desktop.session!;
      await syncDesktop();
      expect(sharedFocus()!['id'], next.id);
      expect(desktop.session!.id, next.id);
      expect(await waiting(), ['session']);

      wait(const Duration(minutes: 44));
      await syncDesktop();
      await syncDesktop();
      expect(sent('session', session.id), hasLength(1));
      expect(sharedSession(session.id), ended.toJson());
      await expectShared(next);
    });

    test('a session paused and resumed while it waits arrives in order',
        () async {
      await startFocus(90);
      final first = desktop.session!;
      await syncDesktop();
      wait(const Duration(minutes: 2));
      await desktop.pauseSession();
      await syncDesktop();
      expect(desktop.pausedFocus, isNotNull);
      wait(const Duration(minutes: 3));
      await desktop.resumeSession();
      final resumed = desktop.session!;
      await syncDesktop();
      expect(server.sharedUploads.where((c) => c['kind'] != 'setting'), isEmpty);
      expect(desktop.session!.id, resumed.id);

      wait(const Duration(minutes: 51));
      await syncDesktop();
      expect(sharedSession(first.id), isNotNull);
      expect(sharedFocus(), isNull);
      expect(await waiting(), unorderedEquals(['focus', 'session']));

      wait(const Duration(minutes: 5));
      await syncDesktop();
      await expectShared(resumed);
      expect(desktop.pausedFocus, isNull);
      expect(sent('focus', resumed.id), hasLength(1));
      expect(sent('session', resumed.id), hasLength(1));
    });

    // Starts a session the server has, although this clock is fast.
    Future<FocusSession> startShared(int minutes) async {
      await startFocus(minutes);
      await syncDesktop();
      wait(const Duration(minutes: 56));
      await syncDesktop();
      final session = desktop.session!;
      await expectShared(session);
      return session;
    }

    test('the end of a session goes up while the next one waits, which then '
        'replaces it', () async {
      final last = await startShared(120);
      await desktop.endSession();
      final ended = desktop.session!;
      expect(ended.end.isBefore(last.end), isTrue);
      wait(const Duration(seconds: 5));
      await startFocus(90);
      final next = desktop.session!;
      await syncDesktop();
      expect(sharedFocus(), ended.toJson());
      expect(sharedSession(last.id), ended.toJson());
      expect(desktop.session!.id, next.id);
      expect(await waiting(), unorderedEquals(['focus', 'session']));

      // The server takes this start now, but not yet over the last session.
      wait(const Duration(minutes: 56));
      await syncDesktop();
      expect(sharedFocus()!['id'], last.id);
      expect(desktop.session!.id, next.id);
      expect(sync.notice ?? '', isEmpty);
      wait(const Duration(minutes: 4));
      await syncDesktop();
      await syncDesktop();
      await expectShared(next);
      expect(sent('focus', next.id), hasLength(1));
      expect(
        sent('focus', last.id).map((c) => (c['value'] as Map)['ended_at']),
        [last.toJson()['ended_at'], ended.toJson()['ended_at']],
      );
    });

    for (final corrected in [false, true]) {
      test('a session started offline after ending one replaces it'
          '${corrected ? ', also once the clock is right' : ''}', () async {
        await startShared(180);
        await desktop.endSession();
        wait(const Duration(seconds: 5));
        await startFocus(90);
        final next = desktop.session!;
        wait(const Duration(minutes: 57));
        if (corrected) ahead = Duration.zero;
        await syncDesktop();
        expect(desktop.session!.id, next.id);
        expect(sync.notice ?? '', isEmpty);
        wait(const Duration(minutes: 3));
        await syncDesktop();
        await expectShared(next);
      });
    }

    test('a shared session paused and resumed keeps running', () async {
      await startShared(180);
      await desktop.pauseSession();
      final paused = desktop.session!;
      await syncDesktop();
      expect(sharedFocus()!['paused_left_ms'], isNotNull);
      wait(const Duration(seconds: 5));
      await desktop.resumeSession();
      final resumed = desktop.session!;
      for (var minute = 0; minute < 61; minute++) {
        await syncDesktop();
        expect(desktop.session!.id, resumed.id);
        expect(desktop.pausedFocus, isNull);
        wait(const Duration(minutes: 1));
      }
      expect(resumed.rootId, paused.rootId);
      await expectShared(resumed);
      expect(sent('focus', resumed.id), hasLength(1));
    });

    test("another device's finished session does not replace the waiting one",
        () async {
      await syncDesktop();
      await startFocus(90);
      final session = desktop.session!;
      final other = phoneSession(
        time.subtract(const Duration(minutes: 30)),
        20,
      );
      fromPhone('focus', 'active', other.toJson());
      fromPhone('session', other.id, other.toJson());
      await syncDesktop();
      expect(desktop.session!.id, session.id);
      expect(desktop.history.map((s) => s.id), contains(other.id));
      wait(const Duration(minutes: 56));
      await syncDesktop();
      await expectShared(session);
    });

    test('focus time that waited stays when another device is focusing by the '
        'time it goes up', () async {
      await startFocus();
      await syncDesktop();
      wait(const Duration(minutes: 20));
      await desktop.endSession();
      final session = desktop.session!;
      await syncDesktop();
      ahead = Duration.zero;
      wait(const Duration(minutes: 36));
      fromPhone('focus', 'active', phoneSession(time, 90).toJson());
      await syncDesktop();
      expect(desktop.session!.id, 'phone');
      expect(
        desktop.history.singleWhere((s) => s.id == session.id).toJson(),
        session.toJson(),
      );
      await syncDesktop();
      expect(sharedSession(session.id), session.toJson());
      expect(await waiting(), isEmpty);
    });

    AiPass pass(String id, DateTime start) => AiPass(
      id: id,
      deviceId: desktop.deviceId,
      source: 'web:example.test',
      start: start,
      end: start.add(const Duration(minutes: 5)),
    );
    StudyPeriod study(String id, DateTime start) => StudyPeriod(
      id: id,
      deviceId: desktop.deviceId,
      source: 'web:example.test',
      start: start,
      end: start.add(const Duration(minutes: 5)),
    );

    test('the history of a session that waits for the end of another device\'s '
        'waits with it', () async {
      final last = await startShared(120);
      await desktop.endSession();
      wait(const Duration(seconds: 5));
      await startFocus(90);
      final next = desktop.session!;
      // Within the 5 minutes the server allows, but over before the last end.
      wait(const Duration(minutes: 56));
      await syncDesktop();
      expect(sharedFocus()!['id'], last.id);
      expect(sent('focus', next.id), isEmpty);
      expect(sharedSession(next.id), isNull);
      expect(await waiting(), unorderedEquals(['focus', 'session']));

      // Another device focuses first: nothing of the waiting one is left.
      ahead = Duration.zero;
      wait(const Duration(minutes: 1));
      fromPhone('focus', 'active', phoneSession(time, 90).toJson());
      wait(const Duration(minutes: 4));
      await syncDesktop();
      expect(desktop.session!.id, 'phone');
    });

    test('a session that never ran before it lost leaves no history', () async {
      await startFocus(90);
      final session = desktop.session!;
      await syncDesktop();
      expect(await store.setting('waiting_focus'), session.id);
      // The clock is set right at once, so the session is still to come.
      ahead = Duration.zero;
      wait(const Duration(minutes: 56));
      fromPhone('focus', 'active', phoneSession(time, 90).toJson());
      await syncDesktop();
      await syncDesktop();
      expect(desktop.session!.id, 'phone');
      expect(desktop.history.map((s) => s.id), isNot(contains(session.id)));
      expect(sharedSession(session.id), isNull);
      expect(await waiting(), isEmpty);
    });

    test('usage waits while the server would refuse its end', () async {
      final start = deviceNow().subtract(const Duration(minutes: 10));
      UsageInterval used(String id, DateTime start, Duration length) =>
          UsageInterval(
            id: id,
            deviceId: desktop.deviceId,
            source: 'web:example.test',
            start: start,
            end: start.add(length),
          );
      await store.putUsage(used('new', start, const Duration(minutes: 10)));
      await store.putUsage(
        used('across', time, const Duration(minutes: 5, milliseconds: 1)),
      );
      await store.putUsage(used('exactly', time, const Duration(minutes: 5)));
      await syncDesktop();
      expect(sync.lastError, isNull);
      expect(server.uploaded.map((u) => u['id']), ['exactly']);
      expect(
        (await store.usage(pendingOnly: true)).map((u) => u.id),
        unorderedEquals(['new', 'across']),
      );
      wait(const Duration(minutes: 56));
      await syncDesktop();
      expect(server.uploaded, hasLength(3));
      expect(await store.usage(pendingOnly: true), isEmpty);
    });

    test('a pass and a study period wait while others go up', () async {
      await store.putAiPasses([
        pass('new', deviceNow()),
        pass('old', time.subtract(const Duration(hours: 1))),
      ]);
      await store.putStudyPeriods([
        study('new', deviceNow()),
        study('old', time.subtract(const Duration(hours: 1))),
      ]);
      await store.putUsage(interval('used', device: desktop.deviceId));
      await syncDesktop();
      expect(server.passes.map((p) => p['id']), ['old']);
      expect(server.studies.map((p) => p['id']), ['old']);
      expect(server.uploaded.single['id'], 'used');
      expect((await store.aiPasses(pendingOnly: true)).single.id, 'new');
      expect((await store.studyPeriods(pendingOnly: true)).single.id, 'new');
      expect(await store.studyPeriods(), hasLength(2));

      wait(const Duration(minutes: 56));
      await syncDesktop();
      final uploads = server.passUploads;
      await syncDesktop();
      expect(server.passUploads, uploads);
      expect(server.passes.map((p) => p['id']), ['old', 'new']);
      expect(server.studies.map((p) => p['id']), ['old', 'new']);
      expect(await store.aiPasses(pendingOnly: true), isEmpty);
      expect(await store.studyPeriods(pendingOnly: true), isEmpty);
    });

    for (final (extra, goes) in [(0, true), (1, false)]) {
      test('a start ${goes ? 'exactly' : 'just over'} 5 minutes ahead '
          '${goes ? 'goes up' : 'waits'}', () async {
        ahead = Duration(minutes: 5, microseconds: extra);
        await startFocus();
        final id = desktop.session!.id;
        await store.putAiPasses([pass('pass', deviceNow())]);
        await store.putStudyPeriods([study('study', deviceNow())]);
        await syncDesktop();
        expect(sharedFocus() != null, goes);
        expect(sharedSession(id) != null, goes);
        expect(server.passes, hasLength(goes ? 1 : 0));
        expect(server.studies, hasLength(goes ? 1 : 0));
        expect(sync.clockAhead == null, goes);
        expect(sync.lastError, isNull);
      });
    }

    test('what waits survives an app restart', () async {
      await startFocus(90);
      final session = desktop.session!;
      await store.putAiPasses([pass('pass', deviceNow())]);
      await syncDesktop();
      desktop.dispose();
      await sync.close();
      sync = CloudSync(client: client, store: store, clock: deviceNow);
      desktop = openController();
      await desktop.initialize(poll: false);
      expect(desktop.session!.id, session.id);
      await syncDesktop();
      expect(sync.clockAhead, isNotNull);
      expect(sharedFocus(), isNull);
      wait(const Duration(minutes: 56));
      await syncDesktop();
      await expectShared(session);
      expect(sent('focus', session.id), hasLength(1));
      expect(server.passes.single['id'], 'pass');
    });

    test('a slow answer does not look like a fast clock', () async {
      ahead = const Duration(minutes: 4, seconds: 55);
      server.deviceDelay = () => wait(const Duration(seconds: 10));
      await syncDesktop();
      expect(sync.clockAhead, isNull);
      ahead = const Duration(minutes: 5, seconds: 30);
      await syncDesktop();
      expect(sync.clockAhead, isNotNull);
    });

    test('without a server time nothing is held back', () async {
      server.sendServerTime = false;
      await startFocus();
      await expectLater(
        syncDesktop(),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', 'P0001'),
        ),
      );
      expect(sync.clockAhead, isNull);
      expect(await waiting(), contains('focus'));
    });

    for (final (name, offset) in [
      ('right', Duration.zero),
      ('slow', const Duration(hours: -1)),
    ]) {
      test('a $name clock sends the same requests in the same order',
          () async {
        ahead = offset;
        await startFocus();
        await desktop.saveRule(rule('games'));
        await store.putAiPasses([pass('pass', deviceNow())]);
        await store.putStudyPeriods([study('study', deviceNow())]);
        await store.putUsage(interval('used', device: desktop.deviceId));
        await syncDesktop();
        wait(const Duration(minutes: 2));
        await desktop.endSession();
        wait(const Duration(seconds: 5));
        await startFocus();
        server.requests.add('--');
        await syncDesktop();
        expect(
          server.requests.skip(1).toList(),
          [
            'POST devices',
            'GET shared_state',
            'POST apply_shared_changes focus',
            'POST apply_shared_changes rule,session,setting',
            'GET shared_state',
            'GET earned_time',
            'POST ai_passes',
            'POST study_periods',
            'POST usage_intervals',
            'GET usage_intervals',
            'GET ai_passes',
            'GET study_periods',
            'GET devices',
            '--',
            'POST devices',
            'POST apply_shared_changes focus',
            'POST apply_shared_changes focus',
            'POST apply_shared_changes session,session',
            'GET shared_state',
            'GET earned_time',
            'GET usage_intervals',
            'GET ai_passes',
            'GET study_periods',
            'GET devices',
          ],
        );
        expect(sync.clockAhead, isNull);
        expect(await store.setting('waiting_focus'), isNull);
        await expectShared(desktop.session!);
      });
    }

    for (final (tracker, size, where) in [
      (_Windows(), const Size(1280, 900), 'Windows settings'),
      (_Android(), const Size(390, 844), "your phone's settings"),
    ]) {
      testWidgets('the app says so until the clock is right, with $where', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(NativeTracker.channel, (_) async => null);
        addTearDown(
          () => messenger.setMockMethodCallHandler(NativeTracker.channel, null),
        );
        desktop.dispose();
        desktop = openController(tracker);
        await desktop.initialize(poll: false);
        desktop.onboarded = true;
        await tester.runAsync(syncDesktop);
        await tester.pumpWidget(GrindsetApp(controller: desktop, cloud: sync));
        await tester.pumpAndSettle();
        const clock = "This device's clock is about 1 hour fast.";
        final notice = find.text("$clock New sessions can't sync yet.");
        final setting = find.text(
          '$clock Turn on automatic time in $where so new focus sessions can sync.',
        );
        expect(notice, findsOneWidget);
        await tester.tap(notice);
        await tester.pumpAndSettle();
        expect(find.text('Account & cloud'), findsOneWidget);
        expect(setting, findsOneWidget);
        expect(find.textContaining('Sync problem'), findsNothing);

        ahead = const Duration(seconds: 3);
        await tester.runAsync(syncDesktop);
        await tester.pumpAndSettle();
        expect(setting, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(GrindsetApp(controller: desktop, cloud: sync));
        await tester.pumpAndSettle();
        expect(find.textContaining('clock is about'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    test('signing out ends the notice', () async {
      await syncDesktop();
      expect(sync.clockAhead, isNotNull);
      await client.auth.signOut(scope: SignOutScope.local);
      expect(sync.clockAhead, isNull);
    });
  });

  test('usage longer than the server takes goes up cut short, and an id it '
      'refuses stays here', () async {
    final start = since.add(const Duration(hours: 1));
    UsageInterval used(String id, Duration length) => UsageInterval(
      id: id,
      deviceId: 'desktop',
      source: 'web:example.test',
      start: start,
      end: start.add(length),
    );
    await store.putUsage(used('film', const Duration(hours: 30)));
    await store.putUsage(used('i' * 201, const Duration(hours: 1)));
    await store.putUsage(used('usual', const Duration(hours: 1)));
    await sync.synchronize(
      deviceId: 'desktop',
      platform: 'Windows',
      since: since,
    );
    expect(sync.lastError, isNull);
    expect(
      {for (final row in server.uploaded) row['id']: row['ended_at']},
      {
        'film': start.add(const Duration(hours: 25)).toIso8601String(),
        'usual': start.add(const Duration(hours: 1)).toIso8601String(),
      },
    );
    expect(await store.usage(pendingOnly: true), isEmpty);
    expect(
      (await store.usage()).firstWhere((u) => u.id == 'film').end,
      start.add(const Duration(hours: 30)),
    );
  });

  group('device renaming', () {
    for (final (name, before, after, confirmed) in [
      ('before the server confirms it', false, false, false),
      ('that is confirmed meanwhile', false, false, true),
      ('made just before', true, false, true),
      ('made twice', true, true, true),
    ]) {
      test('a rename $name while a sync is on its way stays', () async {
        server.trackAllDevices = true;
        await store.saveSetting('device_name', 'Old PC');
        server.deviceLabels['desktop'] = 'Old PC';
        Future<void> rename(String to) async {
          await store.saveSetting('device_name', to);
          await store.saveSetting('device_name_pending', 'true');
        }

        Future<void> run() => sync.synchronize(
          deviceId: 'desktop',
          platform: 'Windows',
          since: since,
        );
        if (before) server.afterUsagePage = () => rename('New PC');
        server.devicesArrived = Completer<void>();
        server.devicesGate = Completer<void>();
        final running = run();
        await server.devicesArrived!.future;
        server.afterUsagePage = null;
        final name = after ? 'Newest PC' : 'New PC';
        if (!before || after) await rename(name);
        if (confirmed) {
          await sync.renameDevice('desktop', name);
          await store.saveSetting('device_name_pending', 'false');
        }
        server.devicesGate!.complete();
        await running;
        expect(await store.setting('device_name'), name);
        await run();
        expect(await store.setting('device_name'), name);
        expect(server.deviceLabels['desktop'], name);
      });
    }

    test('renames remote devices, pushes pending local rename, and adopts remote renames', () async {
      server.trackAllDevices = true;
      final store = LocalStore.memory();
      final client = SupabaseClient(
        server.url,
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      final sync = CloudSync(client: client, store: store);
      final controller = AppController(
        store: store,
        tracker: _Windows(),
        clock: () => DateTime.utc(2026, 11, 10, 12),
      );
      addTearDown(() async {
        controller.dispose();
        await sync.close();
        await store.close();
        client.dispose();
      });
      await controller.initialize(poll: false);
      await client.auth.signInWithPassword(
        email: 'user@example.test',
        password: 'password123',
      );
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: DateTime.utc(2026, 11, 10),
      );
      expect(server.deviceLabels[controller.deviceId], 'Windows device');
      expect(controller.deviceName, isNull);

      // Rename a sibling device directly.
      await sync.renameDevice('phone', '  Pixel 9  ');
      expect(server.deviceLabels['phone'], 'Pixel 9');
      expect(
        sync.devices.firstWhere((d) => d['id'] == 'phone')['label'],
        'Pixel 9',
      );

      // Rename this device locally (offline-style) and sync it up.
      await controller.setDeviceName('Desk PC');
      expect(controller.deviceName, 'Desk PC');
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: DateTime.utc(2026, 11, 10),
      );
      expect(server.deviceLabels[controller.deviceId], 'Desk PC');
      expect(await store.setting('device_name_pending'), 'false');

      // Another device renames this PC on the server; next sync adopts it.
      server.deviceLabels[controller.deviceId] = 'Studio PC';
      await sync.synchronize(
        deviceId: controller.deviceId,
        platform: 'Windows',
        since: DateTime.utc(2026, 11, 10),
      );
      await controller.reloadSharedState();
      expect(server.deviceLabels[controller.deviceId], 'Studio PC');
      expect(controller.deviceName, 'Studio PC');
    });
  });
}
