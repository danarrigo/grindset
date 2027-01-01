import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tzdata.initializeTimeZones);

  ScheduleWindow weekly(List<int> days, num from, num until) => ScheduleWindow(
    weekdays: days,
    startMinute: (from * 60).round(),
    endMinute: (until * 60).round(),
  );
  LockEvent once(String date, num from, num until) => LockEvent(
    date: date,
    startMinute: (from * 60).round(),
    endMinute: (until * 60).round(),
  );
  ScheduleSkip skip(String date, num from, num until) => ScheduleSkip(
    date: date,
    startMinute: (from * 60).round(),
    endMinute: (until * 60).round(),
  );
  // January 2027: the 4th is a Monday.
  DateTime at(int day, [int hour = 0, int minute = 0]) =>
      DateTime.utc(2027, 1, day, hour, minute);

  test('dates must exist', () {
    for (final date in [
      '2027-02-30',
      '2027-02-29',
      '2027-13-01',
      '2027-1-5',
      '0000-01-01',
      '2027-01-05T00:00:00Z',
      'today',
      '',
    ]) {
      expect(() => once(date, 9, 10), throwsArgumentError, reason: date);
      expect(() => skip(date, 9, 10), throwsArgumentError, reason: date);
    }
    expect(once('2028-02-29', 9, 10).date, '2028-02-29');
    expect(() => once('2027-01-05', 9, 9), throwsArgumentError);
    expect(() => once('2027-01-05', 9, 24), throwsArgumentError);
  });

  test('weekly blocks without skipped dates, and one-off blocks', () {
    final schedule = LockSchedule(
      schedules: [
        weekly([1, 2], 9, 17),
      ],
      events: [once('2027-01-06', 10, 11)],
      skips: [skip('2027-01-05', 9, 17), skip('2027-01-04', 9, 16)],
    );
    bool locked(DateTime time) => schedule.contains(time, tz.UTC);
    // A skip with other times skips nothing.
    expect(locked(at(4, 9)), isTrue);
    expect(locked(at(4, 17)), isFalse);
    expect(locked(at(5, 10)), isFalse);
    expect(locked(at(12, 10)), isTrue);
    expect(locked(at(6, 9, 59)), isFalse);
    expect(locked(at(6, 10)), isTrue);
    expect(locked(at(6, 11)), isFalse);
    expect(locked(at(13, 10)), isFalse);
  });

  test('a skip also opens the part after midnight, and only its own', () {
    final schedule = LockSchedule(
      schedules: [
        weekly([1, 2], 22, 7),
      ],
      events: [once('2027-01-08', 23, 1)],
      skips: [skip('2027-01-05', 22, 7)],
    );
    bool locked(DateTime time) => schedule.contains(time, tz.UTC);
    expect(locked(at(5, 6)), isTrue); // Monday's.
    expect(locked(at(5, 23)), isFalse);
    expect(locked(at(6, 6)), isFalse);
    expect(locked(at(12, 23)), isTrue);
    expect(locked(at(13, 6)), isTrue);
    // One-off over midnight.
    expect(locked(at(8, 23)), isTrue);
    expect(locked(at(9, 0, 59)), isTrue);
    expect(locked(at(9, 1)), isFalse);
    expect(locked(at(8, 0, 30)), isFalse);
  });

  test('dates are those of the account timezone', () {
    final jakarta = tz.getLocation('Asia/Jakarta');
    final schedule = LockSchedule(events: [once('2027-01-05', 0, 2)]);
    expect(schedule.contains(at(4, 17), jakarta), isTrue);
    expect(schedule.contains(at(4, 19), jakarta), isFalse);
    expect(schedule.span(at(4, 18), jakarta), (at(4, 17), at(4, 19)));
  });

  test('the locked time runs on across blocks that overlap or touch', () {
    final schedule = LockSchedule(
      schedules: [
        weekly([2], 9, 12),
        weekly([2], 22, 7),
      ],
      events: [
        once('2027-01-05', 12, 14),
        once('2027-01-05', 13, 15),
        once('2027-01-05', 15.25, 16),
        once('2027-01-06', 7, 8),
      ],
    );
    expect(schedule.span(at(5, 10), tz.UTC), (at(5, 9), at(5, 15)));
    expect(schedule.span(at(5, 14, 30), tz.UTC), (at(5, 9), at(5, 15)));
    expect(schedule.span(at(5, 15), tz.UTC), isNull);
    expect(schedule.span(at(5, 23), tz.UTC), (at(5, 22), at(6, 8)));
    expect(schedule.span(at(6, 7, 30), tz.UTC), (at(5, 22), at(6, 8)));
    // Without an opening the search still ends.
    final always = LockSchedule(
      schedules: [
        weekly([1, 2, 3, 4, 5, 6, 7], 0, 12),
        weekly([1, 2, 3, 4, 5, 6, 7], 12, 0),
      ],
    );
    expect(always.span(at(5, 12), tz.UTC)!.$2.isAfter(at(12)), isTrue);
  });

  test('spans follow clock changes', () {
    final paris = tz.getLocation('Europe/Paris');
    // Clocks go forward at 2:00 on 2027-03-28.
    final schedule = LockSchedule(events: [once('2027-03-27', 23, 7)]);
    expect(schedule.span(DateTime.utc(2027, 3, 28, 3), paris), (
      DateTime.utc(2027, 3, 27, 22),
      DateTime.utc(2027, 3, 28, 5),
    ));
  });

  test('the next start today leaves out skipped blocks', () {
    final schedule = LockSchedule(
      schedules: [
        weekly([2], 12, 13),
      ],
      events: [once('2027-01-05', 15, 16), once('2027-01-06', 9, 10)],
      skips: [skip('2027-01-05', 12, 13)],
    );
    expect(schedule.nextStartToday(at(5, 8), tz.UTC), 15 * 60);
    expect(schedule.nextStartToday(at(5, 15), tz.UTC), isNull);
    expect(schedule.nextStartToday(at(12, 8), tz.UTC), 12 * 60);
  });

  test('what is over for more than 2 days is dropped', () {
    final schedule = LockSchedule(
      schedules: [
        weekly([1], 9, 10),
      ],
      events: [
        once('2027-01-07', 9, 10),
        once('2027-01-08', 9, 10),
        once('2027-02-01', 9, 10),
      ],
      skips: [skip('2027-01-04', 9, 10), skip('2027-01-11', 9, 10)],
    );
    final kept = schedule.pruneExpired(at(10, 12), tz.UTC);
    expect(kept.schedules, hasLength(1));
    expect(kept.events.map((e) => e.date), ['2027-01-08', '2027-02-01']);
    expect(kept.skips.map((s) => s.date), ['2027-01-11']);
    // In Auckland it is already the 11th.
    expect(
      schedule
          .pruneExpired(at(10, 12), tz.getLocation('Pacific/Auckland'))
          .events
          .map((e) => e.date),
      ['2027-02-01'],
    );
  });

  test('on means something is locked now or later', () {
    expect(LockSchedule().isOn(at(5), tz.UTC), isFalse);
    final late = LockSchedule(events: [once('2027-01-05', 23, 1)]);
    expect(late.isOn(at(1), tz.UTC), isTrue);
    expect(late.isOn(at(6, 0, 59), tz.UTC), isTrue);
    expect(late.isOn(at(6, 1), tz.UTC), isFalse);
  });

  group('changing one block', () {
    final window = weekly([1, 2, 3], 9, 17);
    final schedule = LockSchedule(
      schedules: [window],
      events: [once('2027-01-08', 9, 10)],
      skips: [skip('2027-01-11', 9, 17), skip('2027-01-12', 9, 17)],
    );

    test('on one date', () {
      final tuesday = schedule.startingOn(at(5)).single;
      final moved = schedule.changeOnce(tuesday, once('2027-01-05', 10, 12));
      expect(moved.contains(at(5, 9), tz.UTC), isFalse);
      expect(moved.contains(at(5, 11), tz.UTC), isTrue);
      expect(moved.contains(at(6, 9), tz.UTC), isTrue);
      final friday = moved.startingOn(at(8)).single;
      expect(moved.changeOnce(friday).events, hasLength(1));
      expect(moved.changeOnce(friday).skips, moved.skips);
    });

    test('every week, keeping skipped dates skipped', () {
      final later = schedule.changeWeekly(window, weekly([1, 3], 10, 18));
      expect(later.contains(at(4, 17), tz.UTC), isTrue);
      expect(later.contains(at(5, 12), tz.UTC), isFalse);
      expect(later.contains(at(11, 12), tz.UTC), isFalse);
      expect(later.skips.single.toJson(), skip('2027-01-11', 10, 18).toJson());
      final gone = schedule.changeWeekly(window);
      expect(gone.schedules, isEmpty);
      expect(gone.skips, isEmpty);
      expect(gone.events, hasLength(1));
    });
  });

  group('the new schedule covers the old one', () {
    final now = at(5, 12); // Tuesday.
    final base = weekly([1, 2, 3, 4, 5], 9, 17);
    bool covers(LockSchedule next, LockSchedule old, [DateTime? from]) =>
        coversLockSchedule(next, old, from ?? now, tz.UTC);
    LockSchedule only(
      List<ScheduleWindow> schedules, [
      List<LockEvent> events = const [],
      List<ScheduleSkip> skips = const [],
    ]) => LockSchedule(schedules: schedules, events: events, skips: skips);

    test('when blocks are added or widened', () {
      expect(covers(only([base]), only([base])), isTrue);
      expect(covers(only([base]), LockSchedule()), isTrue);
      expect(
        covers(only([base], [once('2027-03-01', 20, 21)]), only([base])),
        isTrue,
      );
      expect(
        covers(
          only([
            weekly([1, 2, 3, 4, 5, 6], 8, 18),
          ]),
          only([base]),
        ),
        isTrue,
      );
      // Split in two that touch.
      expect(
        covers(
          only([
            weekly([1, 2, 3, 4, 5], 9, 12),
            weekly([1, 2, 3, 4, 5], 12, 17),
          ]),
          only([base]),
        ),
        isTrue,
      );
    });

    test('not when weekly blocks shrink, even if the next week is kept', () {
      expect(covers(LockSchedule(), only([base])), isFalse);
      final days = [
        for (var day = 4; day <= 14; day++)
          once('2027-01-${'$day'.padLeft(2, '0')}', 9, 17),
      ];
      expect(covers(only([], days), only([base])), isFalse);
    });

    test('not when a date ahead is skipped, however far', () {
      for (final date in ['2027-01-05', '2027-01-06', '2027-06-01']) {
        final skipped = skip(date, 9, 17);
        expect(
          covers(only([base], [], [skipped]), only([base])),
          isFalse,
          reason: date,
        );
        expect(
          covers(only([base], [once(date, 8, 18)], [skipped]), only([base])),
          isTrue,
          reason: date,
        );
        // Taking the skip away locks more.
        expect(covers(only([base]), only([base], [], [skipped])), isTrue);
      }
      expect(
        covers(only([base], [], [skip('2027-01-04', 9, 17)]), only([base])),
        isTrue,
      );
    });

    test('not when a one-off block ahead goes or shrinks', () {
      final far = only([base], [once('2027-05-01', 22, 7)]);
      expect(covers(only([base]), far), isFalse);
      expect(covers(only([base], [once('2027-05-01', 22, 6)]), far), isFalse);
      expect(
        covers(
          only([base], [once('2027-05-01', 21, 0), once('2027-05-02', 0, 7)]),
          far,
        ),
        isTrue,
      );
    });

    test('past minutes do not count', () {
      final today = only([], [once('2027-01-05', 9, 17)]);
      expect(covers(only([], [once('2027-01-05', 11, 17)]), today), isTrue);
      expect(covers(only([], [once('2027-01-05', 13, 17)]), today), isFalse);
      expect(covers(LockSchedule(), today, at(5, 17)), isTrue);
      expect(covers(LockSchedule(), today, at(5, 16, 59)), isFalse);
      // The rest of a block from the evening before.
      final night = only([], [once('2027-01-04', 22, 13)]);
      expect(covers(LockSchedule(), night), isFalse);
      expect(covers(LockSchedule(), night, at(5, 13)), isTrue);
      final skippedNight = only(
        [
          weekly([1], 22, 13),
        ],
        [],
        [skip('2027-01-04', 22, 13)],
      );
      expect(
        covers(
          skippedNight,
          only([
            weekly([1], 22, 13),
          ]),
        ),
        isFalse,
      );
    });

    test('minutes that come again when clocks go back count', () {
      final paris = tz.getLocation('Europe/Paris');
      // 3:00 becomes 2:00 on 2027-10-31, at 1:00 UTC.
      final old = only([], [once('2027-10-31', 2, 2.5)]);
      bool coversAt(int minute) => coversLockSchedule(
        LockSchedule(),
        old,
        DateTime.utc(2027, 10, 31, 0, minute),
        paris,
      );
      expect(coversAt(45), isFalse);
      expect(coversAt(95), isTrue);
    });
  });
}
