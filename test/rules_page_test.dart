import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _WindowsTracker extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsStudyHotkey(bool enabled) async => false;
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => const {};
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  Future<bool> hasAccess() async => true;
  @override
  ForegroundApp? foreground() => null;
}

void main() {
  setUpAll(tzdata.initializeTimeZones);
  final now = DateTime.utc(2026, 11, 10, 10);
  late LocalStore store;
  late AppController controller;

  Future<void> show(WidgetTester tester, {NativeTracker? tracker}) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, (_) async => null);
    final opened = store = LocalStore.memory();
    final made = controller = AppController(
      store: opened,
      tracker: tracker ?? NativeTracker(),
      clock: () => now,
    );
    addTearDown(() async {
      made.dispose();
      await opened.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, null);
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GrindsetApp(controller: controller));
  }

  Future<void> page(WidgetTester tester, int index) async {
    await controller.reloadUsage();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('nav-$index')));
    await tester.pumpAndSettle();
  }

  Future<void> use(String source, {String? device}) => store.putUsage(
    UsageInterval(
      id: '$device$source',
      deviceId: device ?? controller.deviceId,
      source: source,
      start: DateTime.utc(2026, 11, 8, 8),
      end: DateTime.utc(2026, 11, 8, 8, 30),
    ),
  );

  testWidgets('desktop coverage added while the rule syncs is saved, not a '
      'conflict', (tester) async {
    await show(tester);
    await controller.saveRule(
      ActivityRule(
        id: 'chat',
        name: 'Chat',
        sources: ['web:discord.com', 'android:com.discord'],
      ),
    );
    await page(tester, 2);
    await tester.tap(find.byKey(const ValueKey('desktop-coverage-chat')));
    await tester.pumpAndSettle();
    // The account confirms the rule while the editor is open.
    final shared = SharedState(store, clock: () => now);
    final change = (await shared.pending()).single;
    await shared.accept(
      change,
      applied: true,
      record: {
        'kind': 'rule',
        'id': 'chat',
        'revision': 1,
        'value': change.value,
      },
    );
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(
      controller.rules.single.sources,
      containsAll(['web:discord.com', 'windows:discord.exe']),
    );
    expect((await shared.pending()).single.baseRevision, 1);
  });

  testWidgets('a new rule offers this device\'s own apps of the last week', (
    tester,
  ) async {
    await show(tester);
    await use('windows:here.exe');
    await use('android:com.example.phonegame', device: 'phone');
    await controller.saveRule(
      ActivityRule(id: 'o', name: 'Old', sources: ['windows:gone.exe']),
    );
    await page(tester, 2);
    await tester.tap(find.text('Add rule'));
    await tester.pumpAndSettle();
    // Used most this week, on any device.
    expect(find.text('You use these most'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Phonegame'), findsOneWidget);
    // Neither used here nor most used, it is found by searching.
    expect(find.widgetWithText(ListTile, 'gone'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'gone',
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'gone'), findsOneWidget);
  });

  testWidgets('a rule for music leaves YouTube among the suggestions', (
    tester,
  ) async {
    await show(tester);
    final music = categoryPresets.firstWhere(
      (p) => p.name == 'Music and audio',
    );
    await controller.saveRule(
      ActivityRule(id: 'm', name: music.name, sources: music.sources.toList()),
    );
    await page(tester, 2);
    await tester.tap(find.text('Suggestions'));
    await tester.pumpAndSettle();
    final youTube = find.widgetWithText(ActionChip, 'YouTube');
    expect(youTube, findsOneWidget);
    await controller.saveRule(
      ActivityRule(id: 'v', name: 'Video', sources: ['web:youtube.com']),
    );
    await tester.pumpAndSettle();
    expect(youTube, findsNothing);
  });

  testWidgets('Activity offers no limit for Windows itself', (tester) async {
    await show(tester, tracker: _WindowsTracker());
    for (final source in ['windows:explorer.exe', 'windows:game.exe']) {
      await store.putUsage(
        UsageInterval(
          id: source,
          deviceId: controller.deviceId,
          source: source,
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 8, 30),
        ),
      );
    }
    await page(tester, 1);
    expect(find.text('explorer'), findsOneWidget);
    expect(find.byTooltip('Limit game'), findsOneWidget);
    expect(find.byTooltip('Limit explorer'), findsNothing);
  });
}
