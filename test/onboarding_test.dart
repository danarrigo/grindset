import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/data/cloud_sync.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/browser_bridge.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/appearance.dart';
import 'package:grindset/ui/cloud_panel.dart';
import 'package:grindset/ui/icon_color.dart';
import 'package:grindset/ui/onboarding.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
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

/// Refuses to save [refused] until it is cleared.
class _Controller extends AppController {
  _Controller({required super.store, required super.tracker, super.clock});
  String? refused;

  @override
  Future<void> addStarterRule(String name, Set<String> sources, int? minutes) =>
      name == refused
      ? throw StateError('The disk is full.')
      : super.addStarterRule(name, sources, minutes);
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });

  var now = DateTime.utc(2026, 11, 10, 10);
  late LocalStore store;
  late _Controller controller;

  Future<void> open({NativeTracker? tracker}) async {
    now = DateTime.utc(2026, 11, 10, 10);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.channel, (_) async => null);
    final opened = store = LocalStore.memory();
    final made = controller = _Controller(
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
    controller.onboarded = false;
  }

  void viewport(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final next = find.byKey(const ValueKey('onboarding-next'));

  testWidgets('a rule that could not be saved is tried again, the saved ones '
      'are not', (tester) async {
    await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tap(tester, next);
    for (final name in ['Instagram', 'YouTube', 'Reddit', 'Social media']) {
      await tap(tester, find.text(name));
    }
    controller.refused = 'YouTube';
    await tap(tester, next);
    expect(find.textContaining('The disk is full.'), findsOneWidget);
    expect(controller.rules.map((r) => r.name), ['Social media']);

    controller.refused = null;
    await tap(tester, next);
    expect(
      controller.rules.map((r) => r.name),
      unorderedEquals(['Social media', 'YouTube']),
    );
    expect(find.text('A few extras'), findsOneWidget);
  });

  testWidgets('a paired browser extension shows as done', (tester) async {
    await open(tracker: _WindowsTracker());
    viewport(tester, const Size(390, 1200));
    controller.browserBridge = BrowserBridge(
      store: store,
      now: () => now,
      trackingEnabled: () => true,
      restrictions: controller.websiteRestrictions,
    );
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: controller,
        builder: (_, _) => MaterialApp(
          theme: grindsetTheme(Brightness.light),
          home: Onboarding(
            controller: controller,
            onTracking: () {},
            onBrowser: () {},
            onDone: () {},
          ),
        ),
      ),
    );
    await tap(tester, next);
    await tap(tester, next);
    await tap(tester, next);
    expect(find.text('Pair'), findsOneWidget);
    controller.browserBridge!.lastPolicyRequestAt = now;
    await controller.reloadUsage();
    await tester.pumpAndSettle();
    expect(find.text('Pair'), findsNothing);
    expect(find.text('Connected.'), findsOneWidget);
  });

  testWidgets('Sign in opens the form over the last step', (tester) async {
    await open();
    viewport(tester, const Size(390, 844));
    late SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
    });
    final cloud = CloudSync(client: client, store: store);
    addTearDown(() async {
      await cloud.close();
      await tester.runAsync(client.dispose);
    });
    await tester.pumpWidget(GrindsetApp(controller: controller, cloud: cloud));
    await tester.pumpAndSettle();
    await tap(tester, next);
    await tap(tester, next);
    await tap(tester, find.widgetWithText(FilledButton, 'Sign in'));
    expect(find.byType(CloudPanel).hitTestable(), findsOneWidget);
    expect(controller.onboarded, isFalse);
    // Closed again, setup goes on where it was.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(CloudPanel), findsNothing);
    expect(find.text('A few extras'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('the green buttons can be read in ${brightness.name} mode', (
      tester,
    ) async {
      await open();
      viewport(tester, const Size(390, 1200));
      await tester.pumpWidget(
        MaterialApp(
          theme: grindsetTheme(brightness),
          home: Onboarding(
            controller: controller,
            onTracking: () {},
            onFocusHours: () {},
            onDone: () {},
          ),
        ),
      );
      void readable(ButtonStyle style, Set<WidgetState> states) => expect(
        contrastOf(
          style.foregroundColor!.resolve(states)!,
          style.backgroundColor!.resolve(states)!,
        ),
        greaterThanOrEqualTo(4.5),
      );
      await tap(tester, next);
      final length = tester.widget<SegmentedButton<int?>>(
        find.byType(SegmentedButton<int?>),
      );
      readable(length.style!, {WidgetState.selected});
      await tap(tester, next);
      final setUp = find.widgetWithText(FilledButton, 'Set up');
      readable(tester.widget<FilledButton>(setUp).style!, {});
    });
  }
}
