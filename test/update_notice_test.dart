import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockin/app.dart';
import 'package:lockin/app_controller.dart';
import 'package:lockin/data/local_store.dart';
import 'package:lockin/platform/app_updates.dart';
import 'package:lockin/platform/browser_bridge.dart';
import 'package:lockin/platform/native_tracker.dart';
import 'package:lockin/platform/update_watch.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Windows extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
}

class _Extension extends BrowserBridge {
  _Extension(LocalStore store, DateTime Function() now)
    : super(
        store: store,
        now: now,
        trackingEnabled: () => false,
        restrictions: () => const {},
      );
  @override
  bool get isListening => true;
  // As a 1.6.29 Chrome extension would be heard; the real bridge's reading of
  // requests is browser_bridge_test's.
  @override
  List<({String? browser, String? version})> extensionsOlderThan(
    String app,
  ) => [
    if (isOlderVersion('1.6.29', app)) (browser: 'chrome', version: '1.6.29'),
  ];
}

// Source: the approved plan's update notice.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  Future<(AppController, LocalStore)> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _Windows(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    controller.appVersion = '1.6.30';
    return (controller, store);
  }

  testWidgets('the Focus page offers a newer version until dismissed', (
    tester,
  ) async {
    final (controller, store) = await open(tester);
    final opened = <Uri>[];
    final feed = jsonDecode(
      File('site/latest.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final updates = UpdateWatch(
      store: store,
      installed: controller.appVersion!,
      android: false,
      now: () => controller.now,
      open: (url) async {
        opened.add(url);
        return opened.length == 1;
      },
      loadRelease: () async =>
          AppRelease(version: '1.7.0', notes: feed['notes'] as String),
    );
    controller.updates = updates;
    await updates.checkIfDue();
    await tester.pumpWidget(LockinApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('Grindset 1.7.0 is available'), findsOneWidget);
    expect(opened, isEmpty);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(
      opened.single,
      AppRelease(version: '1.7.0', notes: '').downloadUrl(android: false),
    );

    // A browser that will not open leaves the address to type.
    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Download manually: https://'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Dismiss update'));
    await tester.pumpAndSettle();
    expect(find.text('Grindset 1.7.0 is available'), findsNothing);
    expect(find.text('Lock in'), findsOneWidget);
  });

  testWidgets('Settings warns of an older extension and links the release', (
    tester,
  ) async {
    final (controller, store) = await open(tester);
    controller.browserBridge = _Extension(store, () => controller.now);
    final opened = <Uri>[];
    Future<void> settings() async {
      await tester.pumpWidget(
        LockinApp(
          key: UniqueKey(),
          controller: controller,
          openLink: (url) async {
            opened.add(url);
            return true;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('nav-4')));
      await tester.tap(find.byKey(const ValueKey('nav-4')));
      await tester.pumpAndSettle();
    }

    await settings();
    expect(
      find.textContaining(
        'The Chrome extension is 1.6.29, older than Grindset 1.6.30.',
      ),
      findsOneWidget,
    );
    final link = find.text('Open release 1.6.30');
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(
      opened.single.toString(),
      'https://github.com/danarrigo/grindset-releases/releases/tag/v1.6.30',
    );

    controller.appVersion = '1.6.29';
    await settings();
    expect(find.textContaining('older than Grindset'), findsNothing);
    expect(find.textContaining('Open release'), findsNothing);
  });
}
