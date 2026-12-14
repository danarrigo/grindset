import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/app_updates.dart';
import 'package:grindset/platform/update_watch.dart';

// Source: the approved plan's update notice. Grindset reads the feed at most
// once a day while running, offers a newer stable version on a dismissible
// card and in one notification per version, and the Play build skips it.
void main() {
  // The published feed itself, and an install from before it.
  final feed = jsonDecode(
    File('site/latest.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final published = feed['version'] as String;
  const installed = '1.6.14';
  const next = '99.0.0';

  late LocalStore store;
  late DateTime now;
  late int reads;
  late bool blocked;
  late List<(String, Uri)> shown;
  late List<Uri> opened;
  late Future<http.Response> Function() server;

  Future<http.Response> serve(String version) async =>
      http.Response(jsonEncode({...feed, 'version': version}), 200);

  UpdateWatch watch({String version = installed, bool android = false}) =>
      UpdateWatch(
        store: store,
        installed: version,
        android: android,
        now: () => now,
        open: (url) async {
          opened.add(url);
          return true;
        },
        loadRelease: () => const AppUpdates().latest(
          client: MockClient((_) {
            reads++;
            return server();
          }),
        ),
        notify: (release, download) async {
          if (blocked) return false;
          shown.add((release.version, download));
          return true;
        },
      );

  setUp(() {
    store = LocalStore.memory();
    now = DateTime.utc(2026, 11, 10, 10);
    reads = 0;
    blocked = false;
    shown = [];
    opened = [];
    server = () => serve(published);
  });
  tearDown(() => store.close());

  test('the feed is read at most once a day, restarts included', () async {
    final first = watch();
    await first.checkIfDue();
    await first.checkIfDue();
    now = now.add(const Duration(hours: 23, minutes: 59));
    await first.checkIfDue();
    await watch().checkIfDue();
    expect(reads, 1);
    now = now.add(const Duration(minutes: 1));
    await first.checkIfDue();
    expect(reads, 2);
  });

  test('a clock set back does not postpone the next read', () async {
    await watch().checkIfDue();
    now = now.subtract(const Duration(days: 30));
    await watch().checkIfDue();
    expect(reads, 2);
  });

  test('a request that never arrives is retried within the day', () async {
    server = () async => throw http.ClientException('No network');
    final updates = watch();
    await updates.checkIfDue();
    now = now.add(const Duration(minutes: 59));
    await updates.checkIfDue();
    expect(reads, 1);
    server = () => serve(published);
    now = now.add(const Duration(minutes: 1));
    await updates.checkIfDue();
    expect(reads, 2);
    expect(updates.available?.version, published);
  });

  test('an answer without a feed still counts as the day\'s read', () async {
    for (final answer in [
      http.Response('Unavailable', 503),
      http.Response('<html></html>', 200),
    ]) {
      await store.saveSetting('update_checked_at', '');
      reads = 0;
      server = () async => answer;
      final updates = watch();
      await updates.checkIfDue();
      now = now.add(const Duration(hours: 2));
      await updates.checkIfDue();
      expect(reads, 1, reason: '${answer.statusCode}');
      expect(updates.available, isNull);
      expect(shown, isEmpty);
    }
  });

  test('a newer version is offered and announced once', () async {
    final updates = watch(android: true);
    await updates.checkIfDue();
    expect(updates.available?.version, published);
    expect(shown.single.$1, published);
    expect(shown.single.$2.path, endsWith('$published-android-arm64.apk'));
    expect(opened, isEmpty, reason: 'nothing downloads by itself');

    now = now.add(const Duration(days: 1));
    await updates.checkIfDue();
    now = now.add(const Duration(days: 1));
    final restarted = watch(android: true);
    await restarted.checkIfDue();
    expect(shown, hasLength(1));

    server = () => serve(next);
    now = now.add(const Duration(days: 1));
    await restarted.checkIfDue();
    expect(shown.map((s) => s.$1), [published, next]);
  });

  test('the offer survives a restart before the next read', () async {
    await watch().checkIfDue();
    final restarted = watch();
    await restarted.load();
    expect(restarted.available?.version, published);
    await restarted.download(published);
    expect(opened.single.path, endsWith('$published-windows-x64-setup.exe'));
  });

  test('a dismissed version stays hidden until a newer one', () async {
    final updates = watch();
    await updates.checkIfDue();
    await updates.dismiss();
    expect(updates.available, isNull);
    now = now.add(const Duration(days: 1));
    final restarted = watch();
    await restarted.checkIfDue();
    expect(restarted.available, isNull);
    server = () => serve(next);
    now = now.add(const Duration(days: 1));
    await restarted.checkIfDue();
    expect(restarted.available?.version, next);
  });

  test('a blocked notification is shown by a later read', () async {
    blocked = true;
    final updates = watch();
    await updates.checkIfDue();
    expect(updates.available?.version, published);
    blocked = false;
    now = now.add(const Duration(days: 1));
    await updates.checkIfDue();
    expect(shown.single.$1, published);
  });

  test('installing the offered version ends the offer', () async {
    await watch().checkIfDue();
    final updated = watch(version: published);
    await updated.load();
    expect(updated.available, isNull);
    now = now.add(const Duration(days: 1));
    await updated.checkIfDue();
    expect(updated.available, isNull);
    expect(shown, hasLength(1));
  });

  test('Windows and the website APK check; the Play edition does not', () {
    expect(checksForUpdates(windows: true, android: false), isTrue);
    expect(
      checksForUpdates(windows: false, android: true, flavor: 'sideload'),
      isTrue,
    );
    expect(
      checksForUpdates(windows: false, android: true, flavor: 'play'),
      isFalse,
    );
    expect(checksForUpdates(windows: false, android: false), isFalse);
  });

  test('corrupt cached release JSON does not wedge update checks', () async {
    await store.saveSetting('update_release', '{not-json');
    final updates = watch();
    await updates.load();
    expect(updates.available, isNull);
    await updates.checkIfDue();
    expect(updates.available?.version, published);
  });
}
