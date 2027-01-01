import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/unlock_pause_dialog.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _AndroidTracker extends NativeTracker {
  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => true;
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });

  var now = DateTime.utc(2026, 11, 10, 10);
  late AppController controller;

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double text = 1,
    NativeTracker? tracker,
    String? startupWarning,
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, (_) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, null),
    );
    now = DateTime.utc(2026, 11, 10, 10);
    final store = LocalStore.memory();
    final shown = controller = AppController(
      store: store,
      tracker: tracker ?? NativeTracker(),
      clock: () => now,
    );
    addTearDown(() async {
      shown.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      GrindsetApp(controller: controller, startupWarning: startupWarning),
    );
    await tester.pumpAndSettle();
  }

  Future<void> rebuild(WidgetTester tester) async {
    await controller.reloadUsage();
    await tester.pumpAndSettle();
  }

  /// A session that another device started and that ran for [length].
  Future<void> elsewhere(
    WidgetTester tester,
    Duration length, {
    String id = 'phone',
  }) async {
    controller.session = FocusSession(
      id: id,
      phase: SessionPhase.focus,
      start: now,
      end: now.add(length),
    );
    controller.history = [...controller.history, controller.session!];
    now = now.add(length + const Duration(minutes: 1));
    await rebuild(tester);
  }

  group('a session that ran to its end', () {
    test('is told from one ended early by its whole minutes', () {
      const minutes = Duration(minutes: 25);
      expect(ranFullLength(minutes), isTrue);
      expect(ranFullLength(const Duration(minutes: 1)), isTrue);
      // What two pauses can drop.
      expect(ranFullLength(minutes - const Duration(microseconds: 1998)), true);
      for (final early in [
        Duration.zero,
        const Duration(seconds: 59),
        const Duration(minutes: 24, seconds: 59),
        const Duration(minutes: 7, milliseconds: 20),
      ]) {
        expect(ranFullLength(early), isFalse, reason: '$early');
      }
    });

    testWidgets('on another device counts as done, whatever length is set '
        'here', (tester) async {
      await show(tester);
      await controller.setPreferredMinutes(SessionPhase.focus, 50);
      await elsewhere(tester, const Duration(minutes: 25));
      expect(find.text('Focus done'), findsOneWidget);
      expect(find.text('Start break'), findsOneWidget);
    });

    testWidgets('does not include one ended early on another device', (
      tester,
    ) async {
      await show(tester);
      await elsewhere(tester, const Duration(minutes: 40, seconds: 17));
      expect(find.text('Focus done'), findsNothing);
      expect(find.text('Lock in'), findsOneWidget);
    });

    testWidgets('still counts as done after a length was picked and not '
        'started', (tester) async {
      await show(tester);
      await tester.tap(find.text('50 min'));
      await tester.pumpAndSettle();
      await elsewhere(tester, const Duration(minutes: 25));
      expect(find.text('Focus done'), findsOneWidget);

      // Picking the next length puts that away, until the next one ends.
      await tester.tap(find.text('10 min'));
      await tester.pumpAndSettle();
      expect(find.text('Focus done'), findsNothing);
      expect(find.text('10:00'), findsOneWidget);
      await elsewhere(tester, const Duration(minutes: 15), id: 'later');
      expect(find.text('Focus done'), findsOneWidget);
    });
  });

  testWidgets('only a limit that blocks while focusing is on the list', (
    tester,
  ) async {
    await show(tester);
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        dailyMinutes: 60,
        focusBlock: false,
      ),
    );
    await rebuild(tester);
    final semantics = tester.ensureSemantics();
    final listed = find.bySemanticsLabel(RegExp('to keep shut.*YouTube'));
    // A session leaves it open, with earned time on too.
    expect(controller.earnedTimeEnabled, isTrue);
    expect(listed, findsNothing);
    await controller.saveRule(
      ActivityRule.fromJson({
        ...controller.rules.single.toJson(),
        'focus_block': true,
      }),
    );
    await rebuild(tester);
    expect(listed, findsOneWidget);
    semantics.dispose();
  });

  testWidgets('with several notices on a phone held sideways, Lock in can '
      'still be reached', (tester) async {
    await show(
      tester,
      size: const Size(640, 340),
      startupWarning: 'Cloud setup failed. Local mode remains available.',
    );
    controller.trackingEnabled = true;
    for (final (id, site) in [('a', 'youtube.com'), ('b', 'reddit.com')]) {
      await controller.saveRule(
        ActivityRule(
          id: id,
          name: site,
          sources: ['web:$site'],
          dailyMinutes: 5,
        ),
      );
      await controller.store.putUsage(
        UsageInterval(
          id: id,
          deviceId: controller.deviceId,
          source: 'web:$site',
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 8, 4),
        ),
      );
    }
    await controller.setFocusHours([
      ScheduleWindow(
        weekdays: [1, 2, 3, 4, 5, 6, 7],
        startMinute: 11 * 60,
        endMinute: 17 * 60,
      ),
    ]);
    await rebuild(tester);
    expect(find.textContaining('min left today'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Lock in'));
    await tester.pumpAndSettle();
    expect(find.text('Lock in').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    expect(controller.focusing, isTrue);
  });

  testWidgets('strict mode takes the break notice away with the break', (
    tester,
  ) async {
    await show(tester);
    await controller.saveRule(
      ActivityRule(id: 'v', name: 'Video', sources: ['web:youtube.com']),
    );
    await controller.recordUnlock('take a break', 'Lunch', takeBreak: true);
    await rebuild(tester);
    expect(find.textContaining('On a break until'), findsOneWidget);
    await controller.setStrictMode(true);
    await rebuild(tester);
    expect(find.textContaining('On a break until'), findsNothing);
  });

  group('asking the AI again from the phone\'s block screen', () {
    late Completer<({bool allow, String message, int? minutes})> answer;
    final reason = find.byKey(const ValueKey('unlock-reason'));

    Future<void> ask(WidgetTester tester, String source) async {
      controller.requestPassFor(source);
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester) async {
      await show(tester, tracker: _AndroidTracker());
      await controller.saveRule(
        ActivityRule(
          id: 'fun',
          name: 'Fun',
          sources: ['web:youtube.com', 'web:reddit.com'],
        ),
      );
      controller.askAi = ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
        required source,
        required forPass,
      }) => (answer = Completer()).future;
      await ask(tester, 'web:youtube.com');
      expect(find.textContaining('open YouTube, say why.'), findsOneWidget);
    }

    testWidgets('keeps the reason being written', (tester) async {
      await open(tester);
      await tester.enterText(reason, 'A lesson for');
      await ask(tester, 'web:youtube.com');
      expect(find.byType(UnlockPauseDialog), findsOneWidget);
      expect(find.text('A lesson for'), findsOneWidget);
    });

    testWidgets('for another app replaces the question', (tester) async {
      await open(tester);
      await ask(tester, 'web:reddit.com');
      expect(find.byType(UnlockPauseDialog), findsOneWidget);
      expect(find.textContaining('open Reddit, say why.'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();
      expect(find.byType(UnlockPauseDialog), findsNothing);
      expect(find.text('Lock in').hitTestable(), findsOneWidget);
    });

    testWidgets('asks anew once the time it got is over', (tester) async {
      await open(tester);
      await tester.enterText(reason, 'A lesson for school');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pump();
      answer.complete((allow: true, message: 'Okay.', minutes: 5));
      await tester.pumpAndSettle();
      expect(find.text('YouTube is open'), findsOneWidget);
      now = now.add(const Duration(minutes: 6));
      await ask(tester, 'web:youtube.com');
      expect(find.text('YouTube is open'), findsNothing);
      expect(find.byType(UnlockPauseDialog), findsOneWidget);
      expect(reason, findsOneWidget);
      // Ends the pass's timer, which would otherwise outlive the test.
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  });

  for (final width in [320.0, 360.0]) {
    testWidgets('at 200% text and ${width.toInt()} px the bars keep their '
        'parts apart', (tester) async {
      await show(
        tester,
        size: Size(width, 800),
        text: 2,
        tracker: _AndroidTracker(),
      );
      final bar = find.byType(CupertinoTabBar);
      for (final (i, name) in [
        'Focus',
        'Activity',
        'Rules',
        'Devices',
        'Settings',
      ].indexed) {
        final label = tester.getRect(
          find.descendant(of: bar, matching: find.text(name)),
        );
        final icon = tester.getRect(find.byKey(ValueKey('nav-$i')));
        expect(icon.bottom, lessThanOrEqualTo(label.top), reason: name);
        expect(icon.top, greaterThanOrEqualTo(tester.getRect(bar).top));
        expect(label.height, lessThan(20), reason: '$name fits on one line');
      }

      controller.trackingEnabled = true;
      controller.accessGranted = false;
      await tester.tap(find.byKey(const ValueKey('nav-1')));
      await tester.pumpAndSettle();
      final brand = tester.getRect(find.text('Grindset'));
      final status = tester.getRect(
        find.widgetWithText(TextButton, 'Needs attention'),
      );
      expect(brand.right, lessThanOrEqualTo(status.left));
      expect(tester.takeException(), isNull);
    });
  }
}
