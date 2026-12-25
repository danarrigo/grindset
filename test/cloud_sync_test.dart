import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

const _owner = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';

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
  // The time the server's trigger gives a row turned on.
  DateTime earnedClock = DateTime.utc(2026, 11, 10, 10, 1);
  final revoked = <String>{};
  bool refuseDevices = false;
  int loseSharedAcks = 0;
  Completer<void>? studyGate;
  Completer<void>? studyArrived;
  Completer<void>? uploadGate;
  Completer<void>? uploadArrived;
  Completer<void>? earnedGate;
  Completer<void>? earnedArrived;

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
        for (final item in changes) {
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
              } else if (ends(incoming).isAfter(end)) {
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
        if (reusedId) {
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
        for (final row in jsonDecode(body) as List) {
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
        response = [
          {
            'user_id': _owner,
            'id': 'phone',
            'label': 'Android device',
            'platform': 'Android',
            'last_seen_at': '2026-11-10T10:00:00Z',
            'revoked_at': revoked.contains('phone')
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
          response = [
            for (final row in upserted)
              {
                ...row,
                'revoked_at': null,
                if (sendServerTime) 'last_seen_at': _stamp(),
              },
          ];
        }
      } else if (path == '/rest/v1/rpc/revoke_device') {
        revoked.add((jsonDecode(body) as Map)['p_device_id'] as String);
        request.response.statusCode = 204;
      } else if (path == '/rest/v1/earned_time' && request.method == 'POST') {
        if (!(earnedArrived?.isCompleted ?? true)) earnedArrived!.complete();
        await earnedGate?.future;
        final decoded = jsonDecode(body);
        final row = Map<String, dynamic>.from(
          (decoded is List ? decoded.single : decoded) as Map,
        );
        earnedUploads.add(Map.of(row));
        final before = earnedTime;
        earnedTime = {
          ...row,
          'enabled_at': row['enabled'] != true
              ? null
              : before?['enabled'] == true
              ? before!['enabled_at']
              : earnedClock.toIso8601String(),
        };
        response = [earnedTime];
      } else if (path == '/rest/v1/earned_time') {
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
  final since = DateTime.utc(2026, 11, 10);
  UsageInterval interval(
    String id, {
    String device = 'desktop',
    int minutes = 1,
    String source = 'web:example.test',
  }) => UsageInterval(
    id: id,
    deviceId: device,
    source: source,
    start: since.add(const Duration(hours: 9)),
    end: since.add(Duration(hours: 9, minutes: minutes)),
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
    sync = CloudSync(client: client, store: store);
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
      Future<({bool allow, String message, int? minutes})> ask() =>
          sync.checkUnlock(
            what: 'end this focus session early',
            because: 'during your focus session',
            reason: 'Teacher needs the YouTube link',
            localTime: 'Tue 10:05 AM',
            unlocksToday: 1,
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
      });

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
    await desktop.setFocusHours([hours(8, 16)]);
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

  test('the server sets when earned time was turned on, and every device '
      'takes it', () async {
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
    expect(desktop.earnedTimeEnabledAt, clock);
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
    // Turned off and on again, every device takes the new start.
    await phone.setEarnedTime(enabled: false, focusMinutes: 10);
    expect(phone.earnedTimeEnabledAt, isNull);
    await syncPhone();
    await syncDesktop();
    expect(desktop.earnedTimeEnabledAt, isNull);
    await desktop.setEarnedTime(enabled: true, focusMinutes: 10);
    await syncDesktop();
    await syncDesktop();
    await syncPhone();
    expect(desktop.earnedTimeEnabledAt, DateTime.utc(2026, 11, 10, 11));
    expect(phone.earnedTimeEnabledAt, DateTime.utc(2026, 11, 10, 11));
    // A row with no start, from before the server kept one, counts all day.
    server.earnedTime!.remove('enabled_at');
    await syncPhone();
    expect(phone.earnedTimeEnabled, isTrue);
    expect(phone.earnedTimeEnabledAt, isNull);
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
        clock = clock.add(const Duration(minutes: 10));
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
      final phoneStore = LocalStore.memory();
      phoneSync = CloudSync(client: client, store: phoneStore);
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
}
