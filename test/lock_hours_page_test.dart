import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/ui/appearance.dart';
import 'package:grindset/ui/lock_hours_page.dart';
import 'package:grindset/ui/lock_week_grid.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const _desktop = Size(1280, 860);
const _phone = Size(390, 844);

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });

  // Wednesday 2027-01-06, 10:20.
  final now = DateTime.utc(2027, 1, 6, 10, 20);
  final weekdays = ScheduleWindow(
    weekdays: [1, 2, 3, 4, 5],
    startMinute: 9 * 60,
    endMinute: 12 * 60,
  );
  LockEvent once(String date, int from, int until) =>
      LockEvent(date: date, startMinute: from, endMinute: until);

  /// Opens the page; returns what it saved.
  Future<List<LockSchedule>> open(
    WidgetTester tester, {
    Size size = _desktop,
    LockSchedule? schedule,
    List<ScheduleWindow> saved = const [],
    List<String> rules = const ['Games'],
    bool accepts = true,
    Brightness brightness = Brightness.light,
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final results = <LockSchedule>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: grindsetTheme(brightness),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LockHoursPage(
                  schedule: schedule ?? LockSchedule(),
                  saved: saved,
                  location: tz.UTC,
                  now: () => now,
                  focusRules: rules,
                  onSave: (next) async {
                    results.add(next);
                    return accepts;
                  },
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return results;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  /// A point of the grid: [column] of those shown, at [minute].
  Offset spot(WidgetTester tester, int column, num minute, {int columns = 7}) {
    final grid = tester.widget<LockWeekGrid>(find.byType(LockWeekGrid));
    final box = tester.getRect(find.byType(LockWeekGrid));
    final width = (box.width - grid.gutter) / columns;
    return Offset(
      box.left + grid.gutter + (column + .5) * width,
      box.top + minute / 60 * grid.hourHeight,
    );
  }

  Future<void> drag(
    WidgetTester tester,
    Offset from,
    Offset to, {
    bool touch = false,
  }) async {
    final gesture = await tester.startGesture(
      from,
      kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
    );
    if (touch) await tester.pump(const Duration(milliseconds: 600));
    for (var step = 1; step <= 4; step++) {
      await gesture.moveTo(Offset.lerp(from, to, step / 4)!);
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Finder weekly(String date, [int start = 540]) =>
      find.byKey(ValueKey('lock-block-weekly-$date-$start'));
  Finder oneOff(String date, int start) =>
      find.byKey(ValueKey('lock-block-once-$date-$start'));

  testWidgets('a wide window shows the week, now and the rules', (
    tester,
  ) async {
    await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        events: [once('2027-01-09', 10 * 60, 12 * 60)],
      ),
      rules: ['Games', 'Social media'],
    );
    expect(find.text('Jan 4 – 10, 2027'), findsOneWidget);
    expect(find.text('Times use ${tz.UTC.name}'), findsOneWidget);
    expect(find.text('Blocks Games and Social media.'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w.key.toString().contains('lock-block-weekly'),
      ),
      findsNWidgets(5),
    );
    expect(oneOff('2027-01-09', 600), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-now')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lock-today')),
        matching: find.text('6'),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.repeat_rounded), findsNWidgets(5));
    expect(find.byIcon(Icons.event_rounded), findsOneWidget);
    // Opened just before the first block.
    final scroll = tester.getRect(find.byKey(const ValueKey('lock-scroll')));
    expect(tester.getRect(weekly('2027-01-06')).top, closeTo(scroll.top, 30));
  });

  testWidgets('weeks move back, on, and to today', (tester) async {
    await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        skips: [
          ScheduleSkip(date: '2027-01-12', startMinute: 540, endMinute: 720),
        ],
      ),
    );
    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    expect(find.text('Jan 11 – 17, 2027'), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-now')), findsNothing);
    expect(weekly('2027-01-11'), findsOneWidget);
    expect(weekly('2027-01-12'), findsNothing);
    await tester.tap(find.byTooltip('Previous week'));
    await tester.tap(find.byTooltip('Previous week'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 28, 2026 – Jan 3, 2027'), findsOneWidget);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Jan 4 – 10, 2027'), findsOneWidget);
  });

  testWidgets('dragging empty time makes a weekly or a one-off block', (
    tester,
  ) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(schedules: [weekdays]),
    );
    await drag(tester, spot(tester, 3, 13 * 60 + 2), spot(tester, 3, 872));
    expect(find.text('New block'), findsOneWidget);
    expect(find.text('1:00 PM'), findsOneWidget);
    expect(find.text('2:30 PM'), findsOneWidget);
    // Thursday is picked; add Friday.
    await tester.tap(find.widgetWithText(ChoiceChip, 'F'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-07', 780), findsOneWidget);
    expect(weekly('2027-01-08', 780), findsOneWidget);

    // Upwards, as a one-off block.
    await drag(tester, spot(tester, 5, 11 * 60), spot(tester, 5, 10 * 60));
    await tester.tap(find.textContaining('One-off on'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(oneOff('2027-01-09', 600), findsOneWidget);
    await save(tester);
    expect(saved.single.schedules.last.toJson(), {
      'weekdays': [4, 5],
      'start_minute': 780,
      'end_minute': 870,
    });
    expect(
      saved.single.events.single.toJson(),
      once('2027-01-09', 600, 660).toJson(),
    );
    expect(find.byType(LockHoursPage), findsNothing);
  });

  testWidgets('a cancelled drag leaves nothing', (tester) async {
    await open(tester, schedule: LockSchedule(schedules: [weekdays]));
    await drag(tester, spot(tester, 3, 800), spot(tester, 3, 900));
    expect(find.byKey(const ValueKey('lock-preview')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lock-preview')), findsNothing);
  });

  testWidgets('moving a weekly block asks for this day or every week', (
    tester,
  ) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(schedules: [weekdays]),
    );
    // Thursday 9:00 to Saturday 10:00, this day only.
    await drag(tester, spot(tester, 3, 630), spot(tester, 5, 690));
    expect(find.text('Change this weekly block?'), findsOneWidget);
    expect(
      find.text('It repeats Mon-Fri 9:00 AM to 12:00 PM.'),
      findsOneWidget,
    );
    await tester.tap(find.text('This day only'));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-07'), findsNothing);
    expect(oneOff('2027-01-09', 600), findsOneWidget);
    expect(weekly('2027-01-08'), findsOneWidget);

    // Cancel changes nothing.
    await drag(tester, spot(tester, 4, 630), spot(tester, 4, 750));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-08'), findsOneWidget);

    // Friday to Sunday an hour later, every week.
    await drag(tester, spot(tester, 4, 630), spot(tester, 6, 690));
    await tester.tap(find.text('Every week'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(saved.single.schedules.single.toJson(), {
      'weekdays': [1, 2, 3, 4, 7],
      'start_minute': 600,
      'end_minute': 780,
    });
    // Thursday stays as it was changed.
    expect(
      saved.single.skips.single.toJson(),
      ScheduleSkip(
        date: '2027-01-07',
        startMinute: 600,
        endMinute: 780,
      ).toJson(),
    );
    expect(
      saved.single.events.single.toJson(),
      once('2027-01-09', 600, 780).toJson(),
    );
  });

  testWidgets('edges resize, and one-off blocks move without asking', (
    tester,
  ) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        events: [once('2027-01-09', 600, 720)],
      ),
    );
    await drag(tester, spot(tester, 5, 718), spot(tester, 5, 808));
    expect(oneOff('2027-01-09', 600), findsOneWidget);
    await drag(tester, spot(tester, 5, 602), spot(tester, 5, 572));
    expect(oneOff('2027-01-09', 570), findsOneWidget);
    await drag(tester, spot(tester, 5, 700), spot(tester, 6, 760));
    expect(oneOff('2027-01-10', 630), findsOneWidget);

    await drag(tester, spot(tester, 4, 718), spot(tester, 4, 778));
    await tester.tap(find.text('Every week'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(
      saved.single.events.single.toJson(),
      once('2027-01-10', 630, 870).toJson(),
    );
    expect(saved.single.schedules.single.endMinute, 780);
    expect(saved.single.skips, isEmpty);
  });

  testWidgets('a block opens to edit its days, or delete it', (tester) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        events: [once('2027-01-09', 600, 720)],
      ),
    );
    // Nothing changed, so nothing is asked.
    await tester.tap(weekly('2027-01-07'));
    await tester.pumpAndSettle();
    expect(find.text('Edit block'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Every week'), findsNothing);

    await tester.tap(weekly('2027-01-07'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This day only'));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-07'), findsNothing);
    expect(weekly('2027-01-08'), findsOneWidget);

    // New days are for every week.
    await tester.tap(weekly('2027-01-08'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'W'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-06'), findsNothing);

    await tester.tap(oneOff('2027-01-09', 600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(saved.single.schedules.single.weekdays, {1, 2, 4, 5});
    expect(saved.single.skips.single.date, '2027-01-07');
    expect(saved.single.events, isEmpty);
  });

  testWidgets('deleting every week removes the weekly block', (tester) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        events: [once('2027-01-09', 600, 720)],
      ),
    );
    await tester.tap(weekly('2027-01-07'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every week'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.repeat_rounded), findsNothing);
    await save(tester);
    expect(saved.single.schedules, isEmpty);
    expect(saved.single.events, hasLength(1));
  });

  testWidgets('one day of a weekly block gets its own times', (tester) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(schedules: [weekdays]),
    );
    await tester.tap(weekly('2027-01-07'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('One-off on'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This day only'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(
      saved.single.events.single.toJson(),
      once('2027-01-07', 540, 720).toJson(),
    );
    expect(saved.single.skips.single.date, '2027-01-07');
    expect(saved.single.schedules.single.toJson(), weekdays.toJson());
  });

  testWidgets('a block over midnight shows on both days', (tester) async {
    final saved = await open(
      tester,
      schedule: LockSchedule(events: [once('2027-01-07', 22 * 60, 9 * 60)]),
    );
    final tail = find.byKey(
      const ValueKey('lock-block-once-2027-01-07-1320-tail'),
    );
    expect(oneOff('2027-01-07', 1320), findsOneWidget);
    expect(tail, findsOneWidget);
    expect(
      tester.getRect(tail).left,
      greaterThan(tester.getRect(oneOff('2027-01-07', 1320)).left),
    );
    // Dragging the end after midnight keeps the start.
    await tester.drag(
      find.byKey(const ValueKey('lock-scroll')),
      const Offset(0, 1200),
    );
    await tester.pumpAndSettle();
    await drag(tester, spot(tester, 4, 538), spot(tester, 4, 418));
    await save(tester);
    expect(
      saved.single.events.single.toJson(),
      once('2027-01-07', 1320, 420).toJson(),
    );
  });

  testWidgets('a one-off block cannot be in the past', (tester) async {
    await open(
      tester,
      schedule: LockSchedule(
        schedules: [weekdays],
        events: [once('2027-01-09', 600, 720)],
      ),
    );
    await drag(tester, spot(tester, 5, 660), spot(tester, 1, 660));
    expect(find.text('That time is already over.'), findsOneWidget);
    expect(oneOff('2027-01-09', 600), findsOneWidget);
    await tester.tapAt(spot(tester, 0, 14 * 60 + 5));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('One-off on'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('New block'), findsOneWidget);
    expect(find.text('That time is already over.'), findsWidgets);
  });

  testWidgets('off shows the kept blocks, and saves nothing locked', (
    tester,
  ) async {
    final saved = await open(tester, saved: [weekdays], accepts: false);
    expect(find.text('Lock hours are off'), findsOneWidget);
    expect(weekly('2027-01-07'), findsOneWidget);
    await save(tester);
    expect(saved.last.isEmpty, isTrue);
    // Refused, the page stays open.
    expect(find.byType(LockHoursPage), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(find.text('Lock hours are off'), findsNothing);
    await save(tester);
    expect(saved.last.schedules.single.toJson(), weekdays.toJson());
  });

  testWidgets('on without a block asks for one', (tester) async {
    final saved = await open(tester, rules: const []);
    expect(find.textContaining('No rule blocks while you focus'), findsOne);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await save(tester);
    expect(saved, isEmpty);
    expect(
      find.text('Add a block first, or turn Lock hours off.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add block'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(saved.single.schedules.single.toJson(), {
      'weekdays': [3],
      'start_minute': 660,
      'end_minute': 720,
    });
  });

  testWidgets('a phone shows three days under the week', (tester) async {
    final saved = await open(
      tester,
      size: _phone,
      schedule: LockSchedule(schedules: [weekdays]),
    );
    expect(tester.takeException(), isNull);
    expect(weekly('2027-01-05'), findsOneWidget);
    expect(weekly('2027-01-07'), findsOneWidget);
    expect(weekly('2027-01-04'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('lock-day-2027-01-10')));
    await tester.pumpAndSettle();
    expect(weekly('2027-01-08'), findsOneWidget);
    expect(weekly('2027-01-07'), findsNothing);

    // A swipe scrolls; holding first drags.
    final before = spot(tester, 0, 0, columns: 3);
    await drag(
      tester,
      spot(tester, 1, 800, columns: 3),
      spot(tester, 1, 900, columns: 3),
      touch: true,
    );
    expect(spot(tester, 0, 0, columns: 3), before);
    expect(find.text('New block'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.dragFrom(
      spot(tester, 2, 700, columns: 3),
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    expect(spot(tester, 0, 0, columns: 3).dy, lessThan(before.dy));
    expect(find.text('New block'), findsNothing);
    await save(tester);
    expect(saved.single.schedules.last.toJson(), {
      'weekdays': [6],
      'start_minute': 795,
      'end_minute': 900,
    });
  });

  testWidgets('a held block moves, or opens when it is not dragged', (
    tester,
  ) async {
    await open(
      tester,
      size: _phone,
      schedule: LockSchedule(events: [once('2027-01-06', 660, 780)]),
    );
    await drag(
      tester,
      spot(tester, 1, 720, columns: 3),
      spot(tester, 2, 780, columns: 3),
      touch: true,
    );
    expect(oneOff('2027-01-07', 720), findsOneWidget);
    final at = spot(tester, 2, 780, columns: 3);
    await drag(tester, at, at, touch: true);
    expect(find.text('Edit block'), findsOneWidget);
  });

  for (final size in [
    _desktop,
    const Size(640, 700),
    _phone,
    const Size(320, 568),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('fits ${size.width.round()} wide at ${scale}x text', (
        tester,
      ) async {
        await open(
          tester,
          size: size,
          textScale: scale,
          brightness: Brightness.dark,
          schedule: LockSchedule(
            schedules: [weekdays, weekdays],
            events: [once('2027-01-06', 1320, 420)],
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
