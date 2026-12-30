import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/day_blocks.dart';
import 'package:grindset/core/service_catalog.dart';

void main() {
  final day = DateTime.utc(2026, 11, 10);
  final night = DateTime.utc(2026, 11, 11);
  DateTime t(int hour, int minute, [int second = 0]) =>
      DateTime.utc(2026, 11, 10, hour, minute, second);

  UsageInterval use(
    String source,
    DateTime start,
    DateTime end, {
    String device = 'pc',
  }) => UsageInterval(
    id: '$device$source$start',
    deviceId: device,
    source: source,
    start: start,
    end: end,
  );

  List<DayBlock> blocks(List<UsageInterval> rows, {DateTime? until}) =>
      dayBlocks(
        rows,
        from: day,
        until: until ?? night,
        keyOf: (source) => serviceFor(source)?.name ?? source,
      );

  List<(String, DateTime, DateTime)> outline(List<DayBlock> found) => [
    for (final b in found) (b.main.key, b.start, b.end),
  ];

  test('a quarter hour goes to the app used most, with the rest inside', () {
    final found = blocks([
      use('windows:code.exe', t(9, 0), t(9, 10)),
      use('windows:discord.exe', t(9, 10), t(9, 14)),
    ]);
    expect(outline(found), [('windows:code.exe', t(9, 0), t(9, 14))]);
    expect(found.single.used, const Duration(minutes: 14));
    expect(found.single.apps.map((a) => (a.key, a.used)), [
      ('windows:code.exe', const Duration(minutes: 10)),
      ('Discord', const Duration(minutes: 4)),
    ]);
  });

  test('quarter hours of the same app join, until a gap over 10 minutes', () {
    final found = blocks([
      use('windows:code.exe', t(9, 0), t(9, 25)),
      use('windows:code.exe', t(9, 35), t(9, 50)),
      use('windows:code.exe', t(10, 1), t(10, 5)),
    ]);
    expect(outline(found), [
      ('windows:code.exe', t(9, 0), t(9, 50)),
      ('windows:code.exe', t(10, 1), t(10, 5)),
    ]);
    expect(found.first.used, const Duration(minutes: 40));
  });

  test("a site's time is the site's, not its browser's", () {
    final found = blocks([
      use('windows:chrome.exe', t(9, 0), t(9, 14)),
      use('web:youtube.com', t(9, 2), t(9, 12)),
    ]);
    expect(found.single.apps.map((a) => (a.key, a.used)), [
      ('YouTube', const Duration(minutes: 10)),
      ('Chrome', const Duration(minutes: 4)),
    ]);
  });

  test('a site on one device leaves apps on another alone', () {
    final found = blocks([
      use('windows:code.exe', t(9, 0), t(9, 14)),
      use('web:youtube.com', t(9, 0), t(9, 10), device: 'laptop'),
    ]);
    expect(found.single.main.used, const Duration(minutes: 14));
  });

  test('an app and its website on two devices count overlapping time once', () {
    final found = blocks([
      use('web:youtube.com', t(9, 0), t(9, 10)),
      use(
        'android:com.google.android.youtube',
        t(9, 5),
        t(9, 14),
        device: 'phone',
      ),
    ]);
    expect(found.single.main.key, 'YouTube');
    expect(found.single.main.used, const Duration(minutes: 14));
    expect(found.single.main.sources, {
      'web:youtube.com',
      'android:com.google.android.youtube',
    });
  });

  test('an app flashing by makes no block', () {
    expect(blocks([use('windows:code.exe', t(9, 0), t(9, 0, 29))]), isEmpty);
    expect(
      blocks([use('windows:code.exe', t(9, 0), t(9, 0, 30))]),
      hasLength(1),
    );
  });

  test('use across midnight or later than now is cut off', () {
    final found = blocks([
      use('windows:code.exe', DateTime.utc(2026, 11, 9, 23, 50), t(0, 5)),
      use('windows:code.exe', t(11, 0), t(11, 30)),
    ], until: t(11, 10));
    expect(outline(found), [
      ('windows:code.exe', t(0, 0), t(0, 5)),
      ('windows:code.exe', t(11, 0), t(11, 10)),
    ]);
  });

  test('blocks stay in order, apart and complete for any day', () {
    const sources = [
      'windows:code.exe',
      'windows:chrome.exe',
      'web:youtube.com',
      'web:example.test',
      'android:com.instagram.android',
    ];
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final rows = [
        for (var i = 0; i < 120; i++)
          () {
            final start = day.add(Duration(seconds: random.nextInt(86000)));
            return use(
              sources[random.nextInt(sources.length)],
              start,
              start.add(Duration(seconds: 1 + random.nextInt(1500))),
            );
          }(),
      ];
      final found = blocks(rows);
      for (final (i, b) in found.indexed) {
        expect(b.end.isAfter(b.start), isTrue);
        expect(b.used, lessThanOrEqualTo(b.end.difference(b.start)));
        expect(b.apps.every((a) => a.used <= b.main.used), isTrue);
        if (i > 0) expect(b.start.isBefore(found[i - 1].end), isFalse);
      }
      final total = found.fold(Duration.zero, (sum, b) => sum + b.used);
      final all = combinedUsage(rows, from: day, until: night);
      expect(all - total, lessThan(minimumSlotUse * 96));
      expect(total, lessThanOrEqualTo(all));
    }
  });

  test('totals add every block of an app up, most used first', () {
    final totals = blockTotals(
      blocks([
        use('windows:code.exe', t(9, 0), t(9, 10)),
        use('web:youtube.com', t(9, 10), t(9, 14)),
        use('web:youtube.com', t(11, 0), t(11, 12)),
        use('android:com.google.android.youtube', t(12, 0), t(12, 5)),
      ]),
    );
    expect(totals.map((a) => (a.key, a.used)), [
      ('YouTube', const Duration(minutes: 21)),
      ('windows:code.exe', const Duration(minutes: 10)),
    ]);
    expect(totals.first.sources, hasLength(2));
  });

  group('calendar rows', () {
    test('fold three or more quiet hours into one', () {
      expect(calendarRows({0, 4, 7}, 0, 7), [
        (hour: 0, hours: 1),
        (hour: 1, hours: 3),
        (hour: 4, hours: 1),
        (hour: 5, hours: 1),
        (hour: 6, hours: 1),
        (hour: 7, hours: 1),
      ]);
    });

    test('never fold the last hour, where today goes on', () {
      expect(calendarRows({9}, 9, 14), [
        (hour: 9, hours: 1),
        (hour: 10, hours: 4),
        (hour: 14, hours: 1),
      ]);
    });
  });
}
