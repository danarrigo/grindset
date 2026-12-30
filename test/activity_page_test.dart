import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });
  final now = DateTime.utc(2026, 11, 10, 10);

  Future<AppController> show(
    WidgetTester tester,
    Size size, {
    double text = 1,
    bool tracking = false,
    int minutes = 0,
  }) async {
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    controller.trackingEnabled = tracking;
    if (minutes > 0) {
      await store.putUsage(
        UsageInterval(
          id: 'a',
          deviceId: controller.deviceId,
          source: 'web:example.com',
          start: now.subtract(Duration(minutes: minutes)),
          end: now,
        ),
      );
    }
    await controller.reloadUsage();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-1')));
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('with tracking on, an empty day does not ask to enable it', (
    tester,
  ) async {
    await show(tester, const Size(390, 844), tracking: true);
    expect(find.text('No activity yet'), findsOneWidget);
    expect(find.textContaining('Enable tracking'), findsNothing);
  });

  testWidgets('with tracking off, an empty day asks to enable it', (
    tester,
  ) async {
    await show(tester, const Size(390, 844));
    expect(find.textContaining('Enable tracking'), findsOneWidget);
  });

  for (final text in [1.0, 2.0]) {
    testWidgets('the totals can be read in full at 320 px with '
        '${(text * 100).round()}% text', (tester) async {
      await show(
        tester,
        const Size(320, 740),
        text: text,
        tracking: true,
        minutes: 575,
      );
      expect(tester.takeException(), isNull);
      final total = find.text('9 hr 35 min').first;
      expect(tester.widget<Text>(total).overflow, isNull);
      final card = find.ancestor(of: total, matching: find.byType(Material));
      expect(
        tester.getRect(total).right,
        lessThanOrEqualTo(tester.getRect(card.first).right - 15),
      );
      final other = find.ancestor(
        of: find.text('Focused'),
        matching: find.byType(Material),
      );
      expect(tester.getSize(card.first), tester.getSize(other.first));
    });
  }
}
