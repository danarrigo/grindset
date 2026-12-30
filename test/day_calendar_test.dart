import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/appearance.dart';
import 'package:grindset/ui/day_calendar.dart';
import 'package:grindset/ui/day_timeline.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  // Tuesday 2026-11-10, 15:00 in Jakarta.
  late DateTime now;
  late LocalStore store;
  late AppController c;
  var ids = 0;

  /// [hour] and [minute] on the Jakarta clock, [back] days before today.
  DateTime at(int hour, int minute, {int back = 0}) =>
      DateTime.utc(2026, 11, 10 - back, hour - 7, minute);

  Future<void> use(
    String source,
    DateTime start,
    int minutes, {
    String? device,
  }) => store.putUsage(
    UsageInterval(
      id: 'u${ids++}',
      deviceId: device ?? c.deviceId,
      source: source,
      start: start,
      end: start.add(Duration(minutes: minutes)),
    ),
  );

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 8);
    store = LocalStore.memory();
    c = AppController(store: store, tracker: NativeTracker(), clock: () => now);
    await c.initialize(initialTimezone: 'Asia/Jakarta', poll: false);
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(390, 2400),
    double text = 1,
    bool allDevices = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await c.reloadUsage();
    await tester.pumpWidget(
      MaterialApp(
        theme: grindsetTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DayCalendar(
              controller: c,
              deviceId: allDevices ? null : c.deviceId,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder block(String label) => find.bySemanticsLabel(label);

  testWidgets('shows the day in blocks, on the account clock', (tester) async {
    await use('web:youtube.com', at(9, 0), 40);
    await use('web:reddit.com', at(9, 40), 4);
    await use('web:lichess.org', at(14, 0), 30, device: 'phone');
    await show(tester);

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('44 min screen time'), findsOneWidget);
    expect(
      block('YouTube, 9:00 AM – 9:44 AM, 40 min, also Reddit'),
      findsOneWidget,
    );
    // The other device's app is left out; its quiet hours fold.
    expect(find.text('Lichess'), findsNothing);
    expect(find.text('9 AM'), findsOneWidget);
    expect(find.text('Nothing until 3:00 PM'), findsOneWidget);

    await show(tester, allDevices: true);
    expect(block('Lichess, 2:00 PM – 2:30 PM, 30 min'), findsOneWidget);
  });

  testWidgets('a block opens to everything in it', (tester) async {
    await use('web:youtube.com', at(9, 0), 40);
    await use('web:reddit.com', at(9, 40), 4);
    await use('web:lichess.org', at(9, 44), 1);
    await show(tester);
    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );
    expect(inDialog('9:00 AM – 9:45 AM'), findsOneWidget);
    expect(inDialog('40 min'), findsOneWidget);
    expect(inDialog('Reddit'), findsOneWidget);
    expect(inDialog('4 min'), findsOneWidget);
    expect(inDialog('1 min'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('the last seven days are there to pick, each with its own use', (
    tester,
  ) async {
    await use('web:youtube.com', at(9, 0), 40);
    await use('web:reddit.com', at(20, 0, back: 1), 90);
    await use('web:lichess.org', at(20, 0, back: 7), 30);
    await show(tester);
    Finder day(int i) => find.byKey(ValueKey('day-$i'));
    expect(day(0), findsOneWidget);
    expect(day(7), findsNothing);
    expect(
      find.bySemanticsLabel(
        'Monday, November 9, 2026, 1 hr 30 min screen time',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Wednesday, November 4, 2026, 0 min screen time'),
      findsOneWidget,
    );

    await tester.tap(day(5));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);
    expect(block('Reddit, 8:00 PM – 9:30 PM, 1 hr 30 min'), findsOneWidget);
    expect(find.text('YouTube'), findsNothing);
    expect(find.text('Now'), findsNothing);

    await tester.tap(day(0));
    await tester.pumpAndSettle();
    expect(find.text('Wed, Nov 4'), findsOneWidget);
    expect(find.text('Nothing recorded this day.'), findsOneWidget);
    expect(find.text('Lichess'), findsNothing);

    await tester.tap(day(6));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(block('YouTube, 9:00 AM – 9:40 AM, 40 min'), findsOneWidget);
  });

  testWidgets('jumps to now', (tester) async {
    await use('web:youtube.com', at(7, 1), 400);
    await show(tester, size: const Size(390, 700));
    expect(find.text('Now').hitTestable(), findsNothing);
    await tester.tap(find.text('Jump to now'));
    await tester.pumpAndSettle();
    expect(find.text('Now').hitTestable(), findsOneWidget);
  });

  testWidgets('says where the day went, beside it where there is room', (
    tester,
  ) async {
    await use('web:youtube.com', at(9, 0), 40);
    await use('web:youtube.com', at(11, 0), 20);
    await use('web:reddit.com', at(12, 0), 30);
    await show(tester);
    expect(find.text('YouTube  1 hr', findRichText: true), findsOneWidget);
    expect(find.text('Reddit  30 min', findRichText: true), findsOneWidget);
    expect(find.text('Most used'), findsNothing);

    await show(tester, size: const Size(1100, 2400));
    expect(find.text('Most used'), findsOneWidget);
    expect(find.text('YouTube  1 hr', findRichText: true), findsNothing);
    expect(find.text('1 hr'), findsOneWidget);
  });

  testWidgets('past days follow a late sync within a minute', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('day-5')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing recorded this day.'), findsOneWidget);
    await use('web:reddit.com', at(20, 0, back: 1), 30);
    now = now.add(const Duration(seconds: 61));
    await show(tester);
    expect(block('Reddit, 8:00 PM – 8:30 PM, 30 min'), findsOneWidget);
  });

  testWidgets('shows focus sessions beside the blocks', (tester) async {
    c.history = [
      FocusSession(
        id: 'f',
        phase: SessionPhase.focus,
        start: at(10, 0),
        end: at(10, 50),
      ),
      FocusSession(
        id: 'b',
        phase: SessionPhase.rest,
        start: at(10, 50),
        end: at(11, 0),
      ),
    ];
    await show(tester);
    expect(find.text('50 min focused'), findsOneWidget);
    expect(find.byTooltip('Focused 10:00 AM – 10:50 AM'), findsOneWidget);
    expect(find.byTooltip('Focused 10:50 AM – 11:00 AM'), findsNothing);
  });

  testWidgets('says what to do when tracking is off and nothing is there', (
    tester,
  ) async {
    await show(tester);
    expect(
      find.text('Turn on tracking in Settings to see your day here.'),
      findsOneWidget,
    );
  });

  for (final (width, text) in [
    (320.0, 1.0),
    (320.0, 2.0),
    (1280.0, 1.0),
    (1280.0, 2.25),
  ]) {
    testWidgets('blocks of any length fit apart at ${width.toInt()} px with '
        '${(text * 100).toInt()}% text', (tester) async {
      const sources = ['web:youtube.com', 'web:reddit.com', 'web:lichess.org'];
      var start = at(7, 1);
      for (final (i, minutes) in [
        1, 3, 14, 15, 27, 29, 31, 41, 42, 43, 44, 46, //
      ].indexed) {
        await use(sources[i % 3], start, minutes);
        start = start.add(Duration(minutes: minutes + i));
      }
      await show(tester, size: Size(width, 4000), text: text);
      expect(tester.takeException(), isNull);
      final rects = [
        for (final element in find.byType(InkWell).evaluate())
          if (find
              .ancestor(
                of: find.byWidget(element.widget),
                matching: find.byType(DayTimeline),
              )
              .evaluate()
              .isNotEmpty)
            tester.getRect(find.byWidget(element.widget)),
      ]..sort((a, b) => a.top.compareTo(b.top));
      expect(rects.length, greaterThan(5));
      for (final (i, rect) in rects.indexed) {
        expect(rect.height, greaterThanOrEqualTo(21 * text - .01));
        if (i > 0) {
          expect(rect.top, greaterThanOrEqualTo(rects[i - 1].bottom - .01));
        }
      }
    });
  }
}
