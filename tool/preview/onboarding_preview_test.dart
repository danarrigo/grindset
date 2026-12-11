import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Win extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  bool get isAndroid => false;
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

class _Droid extends NativeTracker {
  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => true;
  @override
  Future<bool> hasAccess() async => false;
  @override
  ForegroundApp? foreground() => null;
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter.ttf')))
        .load();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });

  for (final (name, size, tracker) in [
    ('phone', const Size(390, 844), () => _Droid() as NativeTracker),
    ('desktop', const Size(1280, 800), () => _Win() as NativeTracker),
  ]) {
    testWidgets('render $name', (tester) async {
      for (final ch in [NativeTracker.channel, NativeTracker.windowsChannel]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ch,
          (call) async => null,
        );
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final store = LocalStore.memory();
      final c = AppController(
        store: store,
        tracker: tracker(),
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      addTearDown(() async {
        c.dispose();
        await store.close();
      });
      await c.initialize(poll: false);
      c.onboarded = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('s'),
          child: GrindsetApp(controller: c),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 4; i++) {
        await expectLater(
          find.byKey(const ValueKey('s')),
          matchesGoldenFile('out/$name-$i.png'),
        );
        final next = find.byKey(const ValueKey('onboarding-next'));
        if (i == 3 || next.evaluate().isEmpty) break;
        if (i == 1) {
          await tester.tap(find.text('YouTube').first);
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.tap(next);
        await tester.pump(const Duration(seconds: 1));
      }
    });
  }
}
