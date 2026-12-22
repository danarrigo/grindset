import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/block_warning.dart';
import 'package:grindset/core/budget_warning.dart';
import 'package:grindset/core/weekly_insights.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// 18 December 2026 is a Friday. Jakarta is UTC+7 all year, so its midnight
// is 17:00 UTC the day before.
void main() {
  setUpAll(tzdata.initializeTimeZones);
  late tz.Location jakarta;
  setUp(() => jakarta = tz.getLocation('Asia/Jakarta'));

  ActivityRule rule({int? daily = 30, int? weekend = 120}) => ActivityRule(
    id: 'video',
    name: 'Video',
    sources: ['web:youtube.com'],
    focusBlock: false,
    dailyMinutes: daily,
    weekendMinutes: weekend,
  );
  // Noon in Jakarta on the given December day.
  DateTime noon(int day) => DateTime.utc(2026, 12, day, 5);
  UsageInterval use(String id, DateTime start, Duration length) =>
      UsageInterval(
        id: id,
        deviceId: 'phone',
        source: 'web:youtube.com',
        start: start,
        end: start.add(length),
      );

  group('the limit of the day', () {
    test('Friday, Saturday, Sunday and Monday', () {
      final limits = rule();
      expect(limits.minutesOn(noon(18), jakarta), 30);
      expect(limits.minutesOn(noon(19), jakarta), 120);
      expect(limits.minutesOn(noon(20), jakarta), 120);
      expect(limits.minutesOn(noon(21), jakarta), 30);
      for (final day in [18, 19, 20, 21]) {
        expect(rule(weekend: null).minutesOn(noon(day), jakarta), 30);
        expect(
          rule(daily: null, weekend: null).minutesOn(noon(day), jakarta),
          isNull,
        );
      }
    });

    test('goes by the account day: Friday 23:30 UTC is Saturday in '
        'Jakarta', () {
      final late = DateTime.utc(2026, 12, 18, 23, 30);
      expect(isWeekend(late, jakarta), isTrue);
      expect(rule().minutesOn(late, jakarta), 120);
      expect(isWeekend(late, tz.UTC), isFalse);
      expect(rule().minutesOn(late, tz.UTC), 30);
      // Sunday 17:00 UTC is Monday in Jakarta, a second earlier is not.
      expect(rule().minutesOn(DateTime.utc(2026, 12, 20, 17), jakarta), 30);
      expect(
        rule().minutesOn(DateTime.utc(2026, 12, 20, 16, 59, 59), jakarta),
        120,
      );
    });

    test('blocks after the weekend limit on Saturday and the daily one on '
        'Friday', () {
      String? reason(DateTime now, List<UsageInterval> intervals) =>
          blockingReason(
            rule: rule(),
            now: now,
            location: jakarta,
            intervals: intervals,
          );
      final friday = noon(18);
      final saturday = noon(19);
      final hour = [
        use(
          'fri',
          friday.subtract(const Duration(hours: 1)),
          const Duration(hours: 1),
        ),
      ];
      expect(reason(friday, hour), 'Daily budget reached');
      final satHour = [
        use(
          'sat',
          saturday.subtract(const Duration(hours: 1)),
          const Duration(hours: 1),
        ),
      ];
      expect(reason(saturday, satHour), isNull);
      final twoHours = [
        use(
          'sat',
          saturday.subtract(const Duration(hours: 2)),
          const Duration(hours: 2),
        ),
      ];
      expect(reason(saturday, twoHours), 'Daily budget reached');
      expect(
        reason(noon(21), [
          use(
            'mon',
            noon(21).subtract(const Duration(minutes: 30)),
            const Duration(minutes: 30),
          ),
        ]),
        'Daily budget reached',
      );
    });

    test("Friday's time does not count on Saturday", () {
      // Friday 21:00 to 23:59 in Jakarta, then Saturday 00:00 to 01:00.
      final intervals = [
        use(
          'fri',
          DateTime.utc(2026, 12, 18, 14),
          const Duration(minutes: 179),
        ),
        use('sat', DateTime.utc(2026, 12, 18, 17), const Duration(hours: 1)),
      ];
      final saturday = DateTime.utc(2026, 12, 19, 3);
      expect(
        blockingReason(
          rule: rule(),
          now: saturday,
          location: jakarta,
          intervals: intervals,
        ),
        isNull,
      );
      expect(
        blockingReason(
          rule: rule(),
          now: saturday,
          location: jakarta,
          intervals: [
            ...intervals,
            use(
              'more',
              DateTime.utc(2026, 12, 19, 1),
              const Duration(hours: 1),
            ),
          ],
        ),
        'Daily budget reached',
      );
    });
  });

  group('stored and synced', () {
    test('the key is there only when set', () {
      final json = rule().toJson();
      expect(json['daily_minutes'], 30);
      expect(json['weekend_minutes'], 120);
      expect(ActivityRule.fromJson(json).toJson(), json);
      final plain = rule(weekend: null).toJson();
      expect(plain, isNot(contains('weekend_minutes')));
      expect(plain.keys, [
        'id',
        'name',
        'sources',
        'focus_block',
        'daily_minutes',
        'schedules',
      ]);
      expect(ActivityRule.fromJson(plain).weekendMinutes, isNull);
      expect(
        ActivityRule.fromJson({...plain, 'weekend_minutes': null})
            .weekendMinutes,
        isNull,
      );
      expect(
        rule(daily: null, weekend: null).toJson(),
        isNot(contains('weekend_minutes')),
      );
    });

    test('a bad weekend limit is refused', () {
      expect(() => rule(daily: null), throwsArgumentError);
      expect(() => rule(weekend: 0), throwsArgumentError);
      expect(() => rule(weekend: -30), throwsArgumentError);
      final plain = rule(weekend: null).toJson();
      expect(
        () => ActivityRule.fromJson({...plain, 'weekend_minutes': 0}),
        throwsArgumentError,
      );
      expect(
        () => ActivityRule.fromJson({
          ...plain,
          'daily_minutes': null,
          'weekend_minutes': 120,
        }),
        throwsArgumentError,
      );
      expect(
        () => ActivityRule.fromJson({...plain, 'weekend_minutes': '120'}),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => ActivityRule.fromJson({...plain, 'weekend_minutes': 12.5}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('strict mode', () {
    void loosens(ActivityRule old, ActivityRule next) {
      expect(isStricter(old, next), isFalse, reason: 'loosening');
    }

    void tightens(ActivityRule old, ActivityRule next) {
      expect(isStricter(old, next), isTrue, reason: 'stricter');
    }

    test('raising either limit loosens, lowering it does not', () {
      loosens(rule(), rule(daily: 45));
      tightens(rule(daily: 45), rule());
      loosens(rule(), rule(weekend: 150));
      tightens(rule(weekend: 150), rule());
      tightens(rule(), rule(weekend: 60));
      loosens(rule(weekend: 60), rule());
      tightens(rule(), rule());
    });

    test('a weekend limit above the daily one is loosening, below it is '
        'not', () {
      loosens(rule(weekend: null), rule(weekend: 120));
      tightens(rule(weekend: 120), rule(weekend: null));
      tightens(rule(weekend: null), rule(weekend: 15));
      loosens(rule(weekend: 15), rule(weekend: null));
    });

    test('removing every limit loosens, adding one does not', () {
      loosens(rule(), rule(daily: null, weekend: null));
      tightens(rule(daily: null, weekend: null), rule());
    });

    test('a higher weekday limit with no weekend one loosens both ways', () {
      // 30/120 to 60: weekdays go up. 60 to 30/120: weekends go up.
      loosens(rule(), rule(daily: 60, weekend: null));
      loosens(rule(daily: 60, weekend: null), rule());
    });
  });

  group('warnings', () {
    test('near the budget of the day', () {
      List<BudgetWarning> near(DateTime now, Duration used) =>
          nearBudgetWarnings(
            rules: [rule()],
            intervals: [use('u', now.subtract(used), used)],
            now: now,
            location: jakarta,
          );
      expect(
        near(noon(18), const Duration(minutes: 25)).single.limit,
        const Duration(minutes: 30),
      );
      expect(near(noon(19), const Duration(minutes: 25)), isEmpty);
      final saturday = near(noon(19), const Duration(minutes: 100)).single;
      expect(saturday.limit, const Duration(minutes: 120));
      expect(saturday.remaining, const Duration(minutes: 20));
      expect(near(noon(20), const Duration(minutes: 100)), hasLength(1));
      expect(near(noon(21), const Duration(minutes: 100)), isEmpty);
    });

    UpcomingBlock? next(
      DateTime now,
      Duration used, {
      ActivityRule? limits,
      DateTime? breakUntil,
      DateTime? passUntil,
      tz.Location? location,
    }) => upcomingBlock(
      now: now,
      location: location ?? jakarta,
      rules: [limits ?? rule()],
      used: (_) => used,
      breakUntil: breakUntil,
      passUntil: passUntil,
    );

    test('the limit of the day is announced', () {
      const nearly30 = Duration(minutes: 28, seconds: 30);
      const nearly120 = Duration(minutes: 118, seconds: 30);
      expect(next(noon(18), nearly30)?.cause, BlockCause.dailyLimit);
      expect(
        next(noon(18), nearly30)?.at,
        noon(18).add(const Duration(seconds: 90)),
      );
      expect(next(noon(19), nearly30), isNull);
      expect(next(noon(19), nearly120)?.cause, BlockCause.dailyLimit);
      expect(next(noon(20), nearly120)?.cause, BlockCause.dailyLimit);
      expect(next(noon(21), nearly120), isNull);
    });

    test('a limit met only after midnight is not announced', () {
      // 23:59:30 with 1 minute left, in UTC and from Sunday to Monday.
      expect(
        next(
          DateTime.utc(2026, 12, 16, 23, 59, 30),
          const Duration(minutes: 29),
          location: tz.UTC,
        ),
        isNull,
      );
      final sundayLate = DateTime.utc(2026, 12, 20, 16, 59, 30);
      expect(next(sundayLate, const Duration(minutes: 119)), isNull);
      expect(
        next(sundayLate, const Duration(minutes: 119, seconds: 31))?.cause,
        BlockCause.dailyLimit,
      );
      // Friday 23:59 in Jakarta: 1:30 left is past midnight, 0:30 is not.
      final fridayLate = DateTime.utc(2026, 12, 18, 16, 59);
      expect(
        next(fridayLate, const Duration(minutes: 28, seconds: 30)),
        isNull,
      );
      expect(
        next(fridayLate, const Duration(minutes: 29, seconds: 30))?.cause,
        BlockCause.dailyLimit,
      );
    });

    test('a break or AI pass ending after midnight meets the limit of the '
        'new day', () {
      // 1 minute on weekdays, 2 hours on weekends: 1 minute into the new day
      // reaches Monday's limit but not Saturday's.
      final limits = rule(daily: 1, weekend: 120);
      final fridayLate = DateTime.utc(2026, 12, 18, 16, 59);
      final saturdayEarly = DateTime.utc(2026, 12, 18, 17, 1);
      final sundayLate = DateTime.utc(2026, 12, 20, 16, 59);
      final mondayEarly = DateTime.utc(2026, 12, 20, 17, 1);
      expect(
        next(
          fridayLate,
          Duration.zero,
          limits: limits,
          breakUntil: saturdayEarly,
        ),
        isNull,
      );
      expect(
        next(
          sundayLate,
          Duration.zero,
          limits: limits,
          breakUntil: mondayEarly,
        )?.cause,
        BlockCause.breakEnd,
      );
      expect(
        next(
          fridayLate,
          Duration.zero,
          limits: limits,
          passUntil: saturdayEarly,
        ),
        isNull,
      );
      final pass = next(
        sundayLate,
        Duration.zero,
        limits: limits,
        passUntil: mondayEarly,
      );
      expect(pass?.cause, BlockCause.pass);
      expect(pass?.at, mondayEarly);
    });
  });

  test('weekly insights compare each day with its own limit', () {
    // Monday noon in Jakarta; the week runs from Tuesday the 15th.
    final now = noon(21);
    DateTime morning(int day) => DateTime.utc(2026, 12, day, 1);
    final report = WeeklyInsights(
      intervals: [
        use('fri', morning(18), const Duration(minutes: 60)),
        use('sat', morning(19), const Duration(minutes: 60)),
        use('sun', morning(20), const Duration(minutes: 130)),
        use('mon', morning(21), const Duration(minutes: 20)),
      ],
      rules: [rule()],
      deviceId: null,
      now: now,
      location: jakarta,
    );
    final byDay = {for (final day in report.days) day.date.weekday: day};
    expect(byDay[DateTime.friday]!.budgetsReached, ['Video']);
    expect(
      byDay[DateTime.friday]!.budgetOverruns.single.excess,
      const Duration(minutes: 30),
    );
    expect(byDay[DateTime.saturday]!.budgetsReached, isEmpty);
    expect(byDay[DateTime.sunday]!.budgetsReached, ['Video']);
    expect(
      byDay[DateTime.sunday]!.budgetOverruns.single.excess,
      const Duration(minutes: 10),
    );
    expect(byDay[DateTime.monday]!.budgetsReached, isEmpty);
    expect(report.budgetDays, 2);
  });
}
