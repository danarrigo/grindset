import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/weekly_insights.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  UsageInterval row(
    String id,
    DateTime from,
    DateTime to, {
    String source = 'windows:discord.exe',
    String device = 'pc',
  }) => UsageInterval(
    id: id,
    deviceId: device,
    source: source,
    start: from,
    end: to,
  );
  test('weekly totals union overlapping app/site observations and exclude other devices', () {
    final now = DateTime.utc(2026, 11, 16, 12);
    final report = WeeklyInsights(
      intervals: [
        row(
          'app',
          DateTime.utc(2026, 11, 16, 11),
          DateTime.utc(2026, 11, 16, 11, 30),
        ),
        row(
          'web',
          DateTime.utc(2026, 11, 16, 11, 15),
          DateTime.utc(2026, 11, 16, 11, 45),
          source: 'web:youtube.com',
        ),
        row(
          'phone',
          now.subtract(const Duration(hours: 2)),
          now,
          device: 'phone',
        ),
      ],
      rules: [
        ActivityRule(
          id: 'social',
          name: 'Social',
          sources: ['windows:discord.exe', 'web:youtube.com'],
          dailyMinutes: 30,
        ),
      ],
      deviceId: 'pc',
      now: now,
      location: tz.UTC,
    );
    expect(report.total, const Duration(minutes: 45));
    expect(report.matched, const Duration(minutes: 45));
    expect(report.recordedDays, 1);
    expect(report.budgetDays, 1);
    expect(report.days.last.budgetsReached, ['Social']);
    expect(report.days.take(6).every((day) => !day.hasRecords), isTrue);
    expect(report.topSources, hasLength(2));
  });
  test('unknown days are not manufactured as observed zeroes', () {
    final report = WeeklyInsights(
      intervals: [],
      rules: [],
      deviceId: 'pc',
      now: DateTime.utc(2026, 11, 16, 12),
      location: tz.UTC,
    );
    expect(report.recordedDays, 0);
    expect(report.days, hasLength(7));
    expect(report.topSources, isEmpty);
  });
  test('intervals crossing the seven-day boundary and future endpoints are clipped', () {
    final now = DateTime.utc(2026, 11, 16, 12);
    final report = WeeklyInsights(
      intervals: [
        row(
          'past',
          DateTime.utc(2026, 11, 9, 23, 50),
          DateTime.utc(2026, 11, 10, 0, 10),
        ),
        row(
          'future',
          now.subtract(const Duration(minutes: 10)),
          now.add(const Duration(hours: 2)),
        ),
      ],
      rules: [],
      deviceId: 'pc',
      now: now,
      location: tz.UTC,
    );
    expect(report.total, const Duration(minutes: 20));
    expect(report.recordedDays, 2);
    expect(report.days.first.usage, const Duration(minutes: 10));
    expect(report.days.last.usage, const Duration(minutes: 10));
  });
  test('local days respect daylight-saving duration rather than fixed 24-hour bins', () {
    final zone = tz.getLocation('America/New_York');
    final report = WeeklyInsights(
      intervals: [
        row('spring', DateTime.utc(2026, 3, 8, 5), DateTime.utc(2026, 3, 9, 4)),
      ],
      rules: [],
      deviceId: 'pc',
      now: DateTime.utc(2026, 3, 9, 16),
      location: zone,
    );
    final sunday = report.days.singleWhere((day) => day.date.day == 8);
    expect(sunday.usage, const Duration(hours: 23));
    expect(report.total, const Duration(hours: 23));
  });
  test('budget history is explicitly a projection of current source/limit definitions', () {
    final now = DateTime.utc(2026, 11, 16, 12);
    final observations = [
      row('one', now.subtract(const Duration(minutes: 40)), now),
    ];
    WeeklyInsights project(int minutes) => WeeklyInsights(
      intervals: observations,
      rules: [
        ActivityRule(
          id: 'a',
          name: 'A',
          sources: ['windows:Discord.EXE'],
          dailyMinutes: minutes,
        ),
      ],
      deviceId: 'pc',
      now: now,
      location: tz.UTC,
    );
    expect(project(30).budgetDays, 1);
    expect(
      project(30).days.last.budgetOverruns.single.excess,
      const Duration(minutes: 10),
    );
    expect(project(40).days.last.budgetOverruns, isEmpty);
    expect(project(60).budgetDays, 0);
  });

  test('all devices together count time on two devices at once once', () {
    final now = DateTime.utc(2026, 11, 16, 12);
    final report = WeeklyInsights(
      intervals: [
        row(
          'pc',
          DateTime.utc(2026, 11, 16, 9),
          DateTime.utc(2026, 11, 16, 10),
        ),
        row(
          'phone',
          DateTime.utc(2026, 11, 16, 9, 30),
          DateTime.utc(2026, 11, 16, 10, 30),
          device: 'phone',
        ),
        row(
          'phone-earlier',
          DateTime.utc(2026, 11, 14, 20),
          DateTime.utc(2026, 11, 14, 20, 15),
          device: 'phone',
        ),
      ],
      rules: const [],
      deviceId: null,
      now: now,
      location: tz.UTC,
    );
    expect(report.total, const Duration(minutes: 105));
    expect(report.recordedDays, 2);
  });

  group('focus', () {
    FocusSession focus(
      String id,
      DateTime start,
      Duration length, {
      SessionPhase phase = SessionPhase.focus,
    }) => FocusSession(
      id: id,
      phase: phase,
      start: start,
      end: start.add(length),
    );

    test('each day and the week count focus phases only, overlapping time '
        'once, on every device', () {
      final now = DateTime.utc(2026, 11, 16, 12);
      final report = WeeklyInsights(
        intervals: [
          row(
            'app',
            DateTime.utc(2026, 11, 16, 9),
            DateTime.utc(2026, 11, 16, 10),
          ),
        ],
        rules: const [],
        deviceId: 'pc',
        now: now,
        location: tz.UTC,
        focus: [
          focus('a', DateTime.utc(2026, 11, 16, 8), const Duration(hours: 1)),
          // Another device's session overlapping the first half hour.
          focus(
            'b',
            DateTime.utc(2026, 11, 16, 8, 30),
            const Duration(hours: 1, minutes: 5),
          ),
          focus(
            'rest',
            DateTime.utc(2026, 11, 16, 10),
            const Duration(minutes: 15),
            phase: SessionPhase.rest,
          ),
          focus(
            'c',
            DateTime.utc(2026, 11, 13, 7),
            const Duration(minutes: 25),
          ),
          // Older than the 7 days.
          focus('old', DateTime.utc(2026, 11, 1, 7), const Duration(hours: 3)),
        ],
      );
      expect(report.days.last.focused, const Duration(hours: 1, minutes: 35));
      expect(report.days[3].focused, const Duration(minutes: 25));
      expect(
        [for (final day in report.days) day.focused > Duration.zero],
        [false, false, false, true, false, false, true],
      );
      expect(report.focused, const Duration(hours: 2));
      // Focus shows whichever device is selected.
      final phone = WeeklyInsights(
        intervals: const [],
        rules: const [],
        deviceId: 'phone',
        now: now,
        location: tz.UTC,
        focus: [
          focus('a', DateTime.utc(2026, 11, 16, 8), const Duration(hours: 1)),
        ],
      );
      expect(phone.focused, const Duration(hours: 1));
    });

    test('a session over midnight is split at midnight in the account '
        'timezone, and a running one counts up to now', () {
      final jakarta = tz.getLocation('Asia/Jakarta');
      // 23:30 to 00:45 in Jakarta, UTC+7.
      final late = DateTime.utc(2026, 11, 14, 16, 30);
      final now = DateTime.utc(2026, 11, 16, 3);
      final report = WeeklyInsights(
        intervals: const [],
        rules: const [],
        deviceId: null,
        now: now,
        location: jakarta,
        focus: [
          focus('late', late, const Duration(hours: 1, minutes: 15)),
          // Started 20 minutes ago, planned for 50.
          focus(
            'running',
            now.subtract(const Duration(minutes: 20)),
            const Duration(minutes: 50),
          ),
        ],
      );
      expect(report.days[4].date.day, 14);
      expect(report.days[4].focused, const Duration(minutes: 30));
      expect(report.days[5].focused, const Duration(minutes: 45));
      expect(report.days[6].focused, const Duration(minutes: 20));
      expect(report.focused, const Duration(hours: 1, minutes: 35));
    });
  });
}
