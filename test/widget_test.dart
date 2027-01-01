import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, SemanticsProperties;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/cloud_sync.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/browser_bridge.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/block_screen.dart';
import 'package:grindset/ui/breathing_screen.dart';
import 'package:grindset/ui/desktop_shell.dart';
import 'package:grindset/ui/focus_screen.dart';
import 'package:grindset/ui/onboarding.dart';
import 'package:grindset/ui/rule_starters.dart';
import 'package:grindset/ui/source_label.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _WindowsTracker extends NativeTracker {
  @override
  bool get isWindows => true;
  @override
  Future<bool> setWindowsStudyHotkey(bool enabled) async => false;
  // No native side here: no installed app icons.
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => const {};
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> hasAccess() async => true;
  @override
  ForegroundApp? foreground() => null;
}

class _PassAlerts extends CompletionAlerts {
  _PassAlerts() : super(android: false);
  final shown = <String>[];
  @override
  Future<void> showPass(String name, int minutes, DateTime until) async =>
      shown.add(name);
}

class _AndroidTracker extends NativeTracker {
  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => true;
}

class _PlatformTracker extends NativeTracker {
  _PlatformTracker({required this.android});
  final bool android;
  @override
  bool get isAndroid => android;
  @override
  bool get isWindows => !android;
}

class _SteamTracker extends _WindowsTracker {
  @override
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async => {
    for (final name in executables)
      if (name == 'steamwebhelper.exe')
        name: (
          label: 'Steam Client WebHelper',
          icon: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
          ),
        ),
  };
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
          rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
        ))
        .load();
  });

  void viewport(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets(
    'Windows restriction replaces the entire desktop workspace, not just the timer pane',
    (tester) async {
      viewport(tester, const Size(1280, 900));
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
      );
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      controller.blockedSource = 'windows:discord.exe';
      controller.blockMessage = 'Focus session in progress';
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.text('Not now,\nDiscord.'), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-3')), findsNothing);
      expect(tester.getSize(find.byType(Scaffold)), const Size(1280, 900));
      await tester.tap(find.text('Back to work'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-3')), findsOneWidget);
    },
  );

  testWidgets(
    'the Windows block covers open dialogs and keeps the pages mounted',
    (tester) async {
      viewport(tester, const Size(1280, 900));
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
      );
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      await tester.pumpWidget(
        GrindsetApp(controller: controller, changes: changes),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-2')));
      await tester.pumpAndSettle();
      final shell = tester.element(find.byType(DesktopShell));
      unawaited(
        showDialog<void>(
          context: shell,
          builder: (_) => const AlertDialog(title: Text('Half-done edit')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Half-done edit').hitTestable(), findsOneWidget);

      controller.blockedSource = 'windows:discord.exe';
      controller.blockMessage = 'Focus session in progress';
      changes.value++;
      await tester.pumpAndSettle();
      expect(find.text('Not now,\nDiscord.').hitTestable(), findsOneWidget);
      expect(find.text('Half-done edit').hitTestable(), findsNothing);
      expect(
        tester.element(find.byType(DesktopShell, skipOffstage: false)),
        same(shell),
      );

      await tester.tap(find.text('Back to work'));
      changes.value++;
      await tester.pumpAndSettle();
      expect(find.text('Not now,\nDiscord.'), findsNothing);
      expect(find.text('Half-done edit').hitTestable(), findsOneWidget);
      expect(tester.element(find.byType(DesktopShell)), same(shell));
    },
  );

  testWidgets('a blocked Windows app can get a few minutes from the AI', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _WindowsTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.saveRule(
      ActivityRule(id: 'chat', name: 'Chat', sources: ['windows:discord.exe']),
    );
    await controller.setFocusHours([
      ScheduleWindow(
        weekdays: [1, 2, 3, 4, 5, 6, 7],
        startMinute: 0,
        endMinute: 23 * 60 + 59,
      ),
    ]);
    // The pause guards settings; the block screen's ask doesn't wait.
    await controller.setUnlockPause(300);
    String? asked;
    controller.askAi =
        ({
          required what,
          required because,
          required reason,
          required localTime,
          required unlocksToday,
          required source,
          required forPass,
        }) async {
          asked = '$what $because: $reason';
          return (allow: true, message: 'Okay.', minutes: 5);
        };
    controller.blockedSource = 'windows:discord.exe';
    controller.blockMessage = 'Lock hours';
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Need it? Ask AI for a few minutes'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Team call starts now',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('unlock-continue')));
    await tester.pumpAndSettle();
    expect(asked, 'open Discord during Lock hours: Team call starts now');
    // It says how long, with the AI's words, before going back.
    expect(find.text('Discord is open'), findsOneWidget);
    expect(find.text('For 5 min, until 10:05 AM.'), findsOneWidget);
    expect(find.text('Okay.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('unlock-open')));
    await tester.pumpAndSettle();
    expect(find.text('Not now,\nDiscord.'), findsNothing);
    expect(controller.restrictionForSource('windows:discord.exe'), isNull);
    // Ends the pass's timer, which would otherwise outlive the test.
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('a block screen offers the AI only while it can be asked', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 900));
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _WindowsTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    final changes = ValueNotifier(0);
    addTearDown(() async {
      changes.dispose();
      controller.dispose();
      await store.close();
    });
    await controller.saveRule(
      ActivityRule(id: 'chat', name: 'Chat', sources: ['windows:discord.exe']),
    );
    controller.blockedSource = 'windows:discord.exe';
    controller.blockMessage = AppController.noEarnedTime;
    await tester.pumpWidget(
      GrindsetApp(controller: controller, changes: changes),
    );
    await tester.pumpAndSettle();
    final ask = find.text('Need it? Ask AI for a few minutes');
    expect(find.text('Not now,\nDiscord.'), findsOneWidget);
    expect(ask, findsNothing);

    controller.askAi = ({
      required what,
      required because,
      required reason,
      required localTime,
      required unlocksToday,
      required source,
      required forPass,
    }) async => (allow: false, message: 'No', minutes: null);
    changes.value++;
    await tester.pumpAndSettle();
    expect(ask, findsOneWidget);
  });

  Future<(AppController, LocalStore)> open({DateTime Function()? clock}) async {
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: clock ?? () => DateTime.utc(2026, 11, 10, 10),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    return (controller, store);
  }

  Future<void> navigate(WidgetTester tester, int page) async {
    final destination = find.byKey(ValueKey('nav-$page'));
    if (destination.evaluate().isEmpty) {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(destination);
    await tester.tap(destination);
    await tester.pumpAndSettle();
  }

  Future<void> customDuration(WidgetTester tester, String minutes) async {
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Duration ·'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), minutes);
    await tester.tap(find.text('Set duration'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'data controls export without resetting and require explicit reset confirmation',
    (tester) async {
      final (controller, _) = await open();
      viewport(tester, const Size(390, 844));
      var exports = 0;
      var resets = 0;
      await tester.pumpWidget(
        GrindsetApp(
          controller: controller,
          exportData: () async {
            exports++;
            return true;
          },
          resetDevice: () async {
            resets++;
          },
        ),
      );
      await navigate(tester, 4);
      await tester.ensureVisible(find.text('Export data'));
      await tester.tap(find.text('Export data'));
      await tester.pumpAndSettle();
      expect(exports, 1);
      expect(resets, 0);
      await tester.ensureVisible(find.text('Reset this device'));
      await tester.tap(find.text('Reset this device'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Cloud records and other devices are not deleted'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(resets, 0);
      await tester.tap(find.text('Reset this device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset and close'));
      await tester.pumpAndSettle();
      expect(resets, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('isolated Windows tracking does not promise sign-in startup', (
    tester,
  ) async {
    final store = LocalStore.memory();
    final controller = AppController(store: store, tracker: _WindowsTracker());
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    viewport(tester, const Size(800, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 4);
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'This preview does not change Windows sign-in startup.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('start when you sign in to Windows'),
      findsNothing,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(controller.trackingEnabled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lock in starts immediately without a setup form', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(1200, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    expect(find.text('25:00'), findsOneWidget);
    expect(find.text('Lock in'), findsOneWidget);
    expect(find.byTooltip('More options'), findsOneWidget);
    expect(find.byType(CupertinoTabBar), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Focused'), findsNothing);
    expect(find.text('Daily limits'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(FocusScreen),
        matching: find.text('Activity'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(FocusScreen),
        matching: find.text('Rules'),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('nav-2')), findsOneWidget);
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    expect(controller.session?.focusing(controller.now), isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('End session'), findsOneWidget);
    expect(find.text('25:00'), findsOneWidget);
  });

  testWidgets(
    'countdown does not lose a second or show zero before its deadline',
    (tester) async {
      var now = DateTime.utc(2026, 11, 10, 10);
      final (controller, _) = await open(clock: () => now);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.tap(find.text('Lock in'));
      await tester.pumpAndSettle();
      now = now.add(const Duration(milliseconds: 1));
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('25:00'), findsOneWidget);
      now = controller.session!.end.subtract(const Duration(milliseconds: 1));
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('0:01'), findsOneWidget);
      expect(find.text('Focus done'), findsNothing);
      now = controller.session!.end;
      await controller.refresh();
      await tester.pumpAndSettle();
      // A finished focus session offers the break instead of showing 0:00.
      expect(find.text('0:00'), findsNothing);
      expect(find.text('5:00'), findsOneWidget);
      expect(find.text('Focus done'), findsOneWidget);
    },
  );

  testWidgets('a custom session survives closing and reopening SQLite', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('grindset-focus-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/grindset.sqlite');
    var now = DateTime.utc(2026, 11, 10, 10);
    viewport(tester, const Size(400, 560));
    // Drift starts its isolate in the factory, so construction needs real time too.
    await tester.runAsync(() async {
      final firstStore = LocalStore.file(file);
      final first = AppController(
        store: firstStore,
        tracker: NativeTracker(),
        clock: () => now,
      );
      try {
        await first.initialize(poll: false);
        first.onboarded = true;
        await first.setPreferredMinutes(SessionPhase.rest, 8);
        await first.startSession(
          const Duration(minutes: 37),
          SessionPhase.focus,
        );
      } finally {
        first.dispose();
        await firstStore.close();
      }
    });
    now = now.add(const Duration(minutes: 20));
    final restored = (await tester.runAsync(() async {
      final store = LocalStore.file(file);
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
      return controller;
    }))!;
    await tester.pumpWidget(GrindsetApp(controller: restored));
    await tester.pumpAndSettle();
    expect(find.text('17:00'), findsOneWidget);
    expect(find.text('End session'), findsOneWidget);
    expect(restored.preferredMinutes(SessionPhase.focus), 37);
    expect(restored.preferredMinutes(SessionPhase.rest), 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'custom duration validates input and starts the requested timer',
    (tester) async {
      final (controller, _) = await open();
      viewport(tester, const Size(1200, 900));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await customDuration(tester, '0');
      expect(find.text('Choose 1 to 1440 minutes'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '37');
      await tester.tap(find.text('Set duration'));
      await tester.pumpAndSettle();
      expect(find.text('37:00'), findsOneWidget);
      await tester.tap(find.text('Lock in'));
      await tester.pumpAndSettle();
      expect(
        controller.session!.end.difference(controller.session!.start),
        const Duration(minutes: 37),
      );
      expect(find.text('37:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ending early does not replace the remembered duration with elapsed time',
    (tester) async {
      var now = DateTime.utc(2026, 11, 10, 10);
      final (controller, store) = await open(clock: () => now);
      viewport(tester, const Size(1200, 900));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await customDuration(tester, '37');
      await tester.tap(find.text('Lock in'));
      await tester.pumpAndSettle();
      now = now.add(const Duration(minutes: 1, seconds: 20));
      await tester.tap(find.text('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End session').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      final restored = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      addTearDown(restored.dispose);
      await restored.initialize(poll: false);
      restored.onboarded = true;
      await tester.pumpWidget(GrindsetApp(controller: restored));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      expect(find.text('Duration · 37 min'), findsOneWidget);
    },
  );

  testWidgets('activity shows real focus time without stopping the timer', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    final sessionId = controller.session!.id;
    now = now.add(const Duration(minutes: 7));
    await controller.refresh();
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Duration ·'), findsNothing);
    expect(find.text('Switch to break · 5 min'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await navigate(tester, 1);
    expect(find.text('Focused'), findsOneWidget);
    expect(find.text('7 min'), findsOneWidget);
    await navigate(tester, 0);
    expect(find.text('18:00'), findsOneWidget);
    expect(find.text('Focused'), findsNothing);
    expect(controller.session!.id, sessionId);
  });

  testWidgets('duration choices are remembered without starting a session', (
    tester,
  ) async {
    final (controller, store) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await customDuration(tester, '37');
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch to break · 5 min'));
    await tester.pumpAndSettle();
    await customDuration(tester, '8');
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch to focus'));
    await tester.pumpAndSettle();
    expect(find.text('37:00'), findsOneWidget);
    expect(controller.session, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    final restored = AppController(store: store, tracker: NativeTracker());
    addTearDown(restored.dispose);
    await restored.initialize(poll: false);
    restored.onboarded = true;
    await tester.pumpWidget(GrindsetApp(controller: restored));
    await tester.pumpAndSettle();
    expect(find.text('37:00'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to break · 8 min'), findsOneWidget);
    expect(restored.session, isNull);
  });

  testWidgets('tapping a duration chip keeps the chips in place', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    final chip = find.text('50 min');
    final before = tester.getTopLeft(chip);
    await tester.tap(chip);
    await tester.pump();
    expect(find.text('50:00'), findsOneWidget);
    expect(find.text('15 min'), findsOneWidget);
    expect(tester.getTopLeft(chip), before);
    await tester.pumpAndSettle();
    expect(controller.preferredMinutes(SessionPhase.focus), 50);
    expect(tester.getTopLeft(chip), before);
  });

  testWidgets('focus and break keep independent durations through the menu', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await customDuration(tester, '37');
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    now = now.add(const Duration(minutes: 1, seconds: 20));
    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End session').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch to break · 5 min'));
    await tester.pumpAndSettle();
    expect(find.text('5:00'), findsOneWidget);
    await customDuration(tester, '8');
    await tester.tap(find.text('Start break'));
    await tester.pumpAndSettle();
    expect(find.text('8:00'), findsOneWidget);
    expect(find.text('End break'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.tap(find.text('End break'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();
    // After a break, focus is offered again with its own length.
    expect(find.text('37:00'), findsOneWidget);
    expect(find.text('Lock in'), findsOneWidget);
    expect(controller.preferredMinutes(SessionPhase.focus), 37);
    expect(controller.preferredMinutes(SessionPhase.rest), 8);
    expect(controller.session!.running(now), isFalse);
  });

  testWidgets(
    'Focus stays usable with a warning and doubled text on a short phone',
    (tester) async {
      final (controller, _) = await open();
      viewport(tester, const Size(320, 480));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        GrindsetApp(
          controller: controller,
          startupWarning: 'Cloud setup failed. Local mode remains available.',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Cloud setup failed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Lock in'));
      await tester.tap(find.text('Lock in'));
      await tester.pumpAndSettle();
      expect(controller.session!.focusing(controller.now), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('duration can be changed on a phone with the keyboard open', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(320, 640));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duration · 25 min'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '45');
    await tester.ensureVisible(find.text('Set duration'));
    await tester.tap(find.text('Set duration'));
    await tester.pumpAndSettle();
    expect(find.text('45:00'), findsOneWidget);
    expect(controller.session, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the block screen has no way around the block, only a way out', (
    tester,
  ) async {
    final (controller, _) = await open();
    await controller.saveRule(
      ActivityRule(
        id: 'browser',
        name: 'Browser',
        sources: ['windows:chrome.exe'],
        dailyMinutes: 1,
      ),
    );
    controller.blockedSource = 'windows:chrome.exe';
    controller.blockMessage = 'Daily budget reached.';
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    expect(find.text('Daily budget reached.'), findsOneWidget);
    expect(find.textContaining('5 minutes'), findsNothing);
    await tester.tap(find.text('Back to work'));
    await tester.pumpAndSettle();
    expect(controller.blockedSource, isNull);
    expect(controller.rules.single.dailyMinutes, 1);
    expect(find.text('Lock in'), findsOneWidget);
    expect(controller.session, isNull);
  });

  // Source: "there should be like something showing how much earned minutes
  // already ... own line above today". The desktop sidebar leaves the balance
  // out, as the owner later asked.
  testWidgets('the balance shows only while a rule blocks something', (
    tester,
  ) async {
    viewport(tester, const Size(1120, 720));
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _WindowsTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    controller.history = [
      FocusSession(
        id: 'morning',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 8),
        end: DateTime.utc(2026, 11, 10, 9),
      ),
    ];
    await controller.saveRule(
      ActivityRule(
        id: 'watch',
        name: 'Watch',
        sources: ['web:tracked.test'],
        focusBlock: false,
      ),
    );
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    final today = find.textContaining('Today  ', findRichText: true);
    final earned = find.textContaining('Earned  ', findRichText: true);
    expect(earned, findsNothing);

    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(earned).dy,
      lessThan(tester.getTopLeft(today).dy),
    );
    expect(
      tester.widget<RichText>(today).text.toPlainText(),
      endsWith('1 session'),
    );
    // The Focus line is the one place on the desktop that states it.
    expect(find.textContaining('12 min left'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('earned time explains breaks and the AI only when offered', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(390, 844));
    await controller.saveRule(
      ActivityRule(id: 'video', name: 'Video', sources: ['web:youtube.com']),
    );
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    Future<({bool breaks, bool ai})> explained() async {
      await tester.tap(find.textContaining('Earned  ', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('How earned time works'), findsOneWidget);
      final shown = (
        breaks: find.text('Breaks').evaluate().isNotEmpty,
        ai: find.text('Asking AI').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      return shown;
    }

    expect(await explained(), (breaks: false, ai: false));

    await controller.setUnlockPause(30);
    controller.askAi = ({
      required what,
      required because,
      required reason,
      required localTime,
      required unlocksToday,
      required source,
      required forPass,
    }) async => (allow: false, message: 'No', minutes: null);
    expect(await explained(), (breaks: true, ai: true));

    await controller.setStrictMode(true);
    expect(await explained(), (breaks: false, ai: true));
  });

  testWidgets('all mobile pages fit at 320 pixels with enlarged text', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(320, 740));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final index in [1, 2, 3, 4, 0]) {
      await navigate(tester, index);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Page $index must not overflow',
      );
    }
  });

  testWidgets(
    'a completed session waits for the next phase to be manually started',
    (tester) async {
      var now = DateTime.utc(2026, 11, 10, 10);
      final (controller, _) = await open(clock: () => now);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('screen'),
          child: GrindsetApp(controller: controller),
        ),
      );
      await tester.tap(find.text('Lock in'));
      await tester.pumpAndSettle();
      now = now.add(const Duration(minutes: 26));
      await controller.refresh();
      await tester.pumpAndSettle();
      // The break is one tap away, never started on its own.
      expect(find.text('5:00'), findsOneWidget);
      expect(find.text('Focus done'), findsOneWidget);
      expect(controller.session!.running(now), isFalse);
      await expectLater(
        find.byKey(const ValueKey('screen')),
        matchesGoldenFile('goldens/mobile-complete.png'),
      );
      await tester.tap(find.text('Start break'));
      await tester.pumpAndSettle();
      expect(find.text('5:00'), findsOneWidget);
      expect(controller.session!.phase, SessionPhase.rest);
      await expectLater(
        find.byKey(const ValueKey('screen')),
        matchesGoldenFile('goldens/mobile-break.png'),
      );
      // After the break, focus is offered again.
      now = now.add(const Duration(minutes: 6));
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Break over'), findsOneWidget);
      expect(find.text('25:00'), findsOneWidget);
      expect(find.text('Lock in'), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    },
  );

  testWidgets('the day after a session, focus is offered first again', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 22);
    final (controller, _) = await open(clock: () => now);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    void offersFocus() {
      expect(find.text('Focus done'), findsNothing);
      expect(find.text('Break over'), findsNothing);
      expect(find.text('25:00'), findsOneWidget);
      expect(find.text('Lock in'), findsOneWidget);
    }

    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    now = DateTime.utc(2026, 11, 10, 22, 30);
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Focus done'), findsOneWidget);
    expect(find.text('Start break'), findsOneWidget);

    // Left open overnight, then closed and opened.
    now = DateTime.utc(2026, 11, 11, 8);
    await controller.refresh();
    await tester.pumpAndSettle();
    offersFocus();
    await reopen();
    offersFocus();

    // Nor does a break from the day before offer another one.
    await controller.startSession(const Duration(minutes: 5), SessionPhase.rest);
    now = DateTime.utc(2026, 11, 12, 8);
    await reopen();
    offersFocus();
  });

  testWidgets('a rule can be added on a phone while the keyboard is open', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    await tester.tap(find.text('Add rule'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    // Typed websites and app IDs keep working, whatever the keyboard
    // capitalizes. Enter adds what was typed.
    final search = find.widgetWithText(TextField, 'Search apps and websites');
    for (final typed in [
      'Android:com.google.android.youtube',
      'Web:YouTube.COM',
    ]) {
      await tester.ensureVisible(search);
      await tester.enterText(search, typed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Add '), findsWidgets);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    expect(tester.testTextInput.setClientArgs!['autocorrect'], isFalse);
    expect(tester.testTextInput.setClientArgs!['enableSuggestions'], isFalse);
    // Typed identifiers name the rule until a name is typed.
    final name = find.widgetWithText(TextFormField, 'Rule name');
    expect(
      tester.widget<TextFormField>(name).controller!.text,
      'com.google.android.youtube and youtube.com',
    );
    await tester.ensureVisible(name);
    await tester.enterText(name, 'YouTube');
    // Let the field finish scrolling its caret into view first.
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(controller.rules.single.name, 'YouTube');
    expect(
      controller.rules.single.sources,
      containsAll(['android:com.google.android.youtube', 'web:youtube.com']),
    );
    expect(find.text('YouTube'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('starter rules are reviewed before saving and stay editable', (
    tester,
  ) async {
    final (controller, store) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('starter-screen'),
        child: GrindsetApp(controller: controller),
      ),
    );
    await navigate(tester, 2);
    expect(find.text('Suggestions'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('starter-screen')),
      matchesGoldenFile('goldens/mobile-rule-starters.png'),
    );
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    expect(find.text('Instagram'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(controller.rules, isEmpty);
    expect(controller.trackingEnabled, isFalse);

    await tester.ensureVisible(find.text('Instagram'));
    await tester.tap(find.text('Instagram'));
    await tester.pumpAndSettle();
    expect(find.text('Limit Instagram'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Instagram'), findsOneWidget);
    expect(controller.rules, isEmpty);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await store.rules(), isEmpty);

    await tester.ensureVisible(find.text('YouTube'));
    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    // The preset's app and websites show as one named row, no raw IDs.
    expect(find.text('Android app · youtube.com · youtu.be'), findsOneWidget);
    expect(find.textContaining('android:'), findsNothing);
    expect(
      find.text(
        'YouTube is blocked while you focus and after 30 min a day. It opens only on time you earned by focusing. You can turn this off in Settings.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Minutes a day'),
      '45',
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'YouTube is blocked while you focus and after 45 min a day. It opens only on time you earned by focusing. You can turn this off in Settings.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    final rule = controller.rules.single;
    expect(rule.name, 'YouTube');
    expect(rule.dailyMinutes, 45);
    expect(rule.focusBlock, isTrue);
    expect(rule.schedules, isEmpty);
    expect(
      rule.sources,
      containsAll([
        'web:youtube.com',
        'web:youtu.be',
        'android:com.google.android.youtube',
      ]),
    );
    expect((await store.rules()).single.encode(), rule.encode());
    expect(find.widgetWithText(ActionChip, 'YouTube'), findsNothing);
    expect(controller.trackingEnabled, isFalse);
    expect(controller.usage, isEmpty);

    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    expect(find.text('Edit rule'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '45'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.rules.single.encode(), rule.encode());
  });

  testWidgets('starter suggestions respect existing custom and alias rules', (
    tester,
  ) async {
    final (controller, store) = await open();
    final original = ActivityRule(
      id: 'my-news-rule',
      name: 'My news habit',
      sources: ['web:mobile.twitter.com'],
      focusBlock: false,
      dailyMinutes: 12,
    );
    await controller.saveRule(original);
    final saved = (await store.rules()).single.encode();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    // With rules saved, suggestions are folded until opened.
    expect(find.text('Instagram'), findsNothing);
    await tester.ensureVisible(find.text('Suggestions'));
    await tester.tap(find.text('Suggestions'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, 'X'), findsNothing);
    await tester.ensureVisible(find.text('Instagram'));
    await tester.tap(find.text('Instagram'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(controller.rules, hasLength(2));
    expect(
      (await store.rules()).singleWhere((r) => r.id == original.id).encode(),
      saved,
    );
    expect(find.widgetWithText(ActionChip, 'Instagram'), findsNothing);
  });

  testWidgets('starter rules fit a short phone with enlarged text', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    await tester.ensureVisible(find.text('Discord'));
    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(controller.rules.single.name, 'Discord');
    expect(controller.rules.single.dailyMinutes, 30);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop workspace exposes navigation and Discord app coverage', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(1120, 720));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('desktop-workspace'),
        child: GrindsetApp(controller: controller),
      ),
    );
    expect(find.byKey(const ValueKey('nav-2')), findsOneWidget);
    await navigate(tester, 2);
    expect(find.text('Social media'), findsOneWidget);
    expect(find.text('Games'), findsOneWidget);
    await tester.ensureVisible(find.text('Discord'));
    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(
      controller.rules.single.sources,
      containsAll([
        'windows:discord.exe',
        'windows:discordptb.exe',
        'windows:discordcanary.exe',
      ]),
    );
    await expectLater(
      find.byKey(const ValueKey('desktop-workspace')),
      matchesGoldenFile('goldens/desktop-rules.png'),
    );
    await navigate(tester, 4);
    expect(find.text('App updates'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('desktop-workspace')),
      matchesGoldenFile('goldens/desktop-settings.png'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop keyboard navigation preserves the running timer', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(1120, 720));
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    final sessionId = controller.session!.id;
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Your rules'), findsOneWidget);
    expect(controller.session!.id, sessionId);
    expect(controller.session!.running(controller.now), isTrue);
  });

  testWidgets('desktop navigation stays usable with doubled text', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(1120, 600));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    await navigate(tester, 4);
    expect(find.text('App updates'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('existing Discord rules can explicitly gain desktop coverage', (
    tester,
  ) async {
    final (controller, store) = await open();
    await controller.saveRule(
      ActivityRule(
        id: 'old-discord',
        name: 'Work chat',
        sources: ['web:discord.com', 'android:com.discord'],
        dailyMinutes: 45,
        focusBlock: false,
      ),
    );
    viewport(tester, const Size(1120, 720));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    await tester.tap(
      find.byKey(const ValueKey('desktop-coverage-old-discord')),
    );
    await tester.pumpAndSettle();
    expect(
      (await store.rules()).single.sources,
      isNot(contains('windows:discord.exe')),
    );
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    final rule = controller.rules.single;
    expect(rule.id, 'old-discord');
    expect(rule.name, 'Work chat');
    expect(rule.dailyMinutes, 45);
    expect(rule.focusBlock, isFalse);
    expect(rule.sources, contains('windows:discord.exe'));
    expect(
      find.byKey(const ValueKey('desktop-coverage-old-discord')),
      findsNothing,
    );
  });

  testWidgets('a category starter is one editable combined rule', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(1120, 720));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 2);
    await tester.tap(find.text('Messaging'));
    await tester.pumpAndSettle();
    expect(find.text('Limit messaging'), findsOneWidget);
    expect(controller.rules, isEmpty);
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    expect(controller.rules.single.name, 'Messaging');
    expect(controller.rules.single.dailyMinutes, 30);
    expect(
      controller.rules.single.sources,
      containsAll([
        'windows:discord.exe',
        'windows:telegram.exe',
        'windows:signal.exe',
        'android:com.whatsapp',
      ]),
    );
    expect(
      controller.rules.single.sources,
      isNot(contains('web:instagram.com')),
    );
    await tester.ensureVisible(find.text('Suggestions'));
    await tester.tap(find.text('Suggestions'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Messaging'),
        matching: find.byType(ActionChip),
      ),
      findsNothing,
    );
    expect(find.text('Social media'), findsOneWidget);
    expect(controller.trackingEnabled, isFalse);
  });

  testWidgets('rules show individual budgets using merged device usage', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 10, 10, 20);
    final (controller, store) = await open(clock: () => now);
    await controller.saveRule(
      ActivityRule(
        id: 'youtube',
        name: 'YouTube',
        dailyMinutes: 30,
        sources: ['web:youtube.com', 'android:youtube'],
      ),
    );
    await controller.saveRule(
      ActivityRule(
        id: 'social',
        name: 'Social',
        dailyMinutes: 10,
        sources: ['android:social'],
      ),
    );
    for (final interval in [
      UsageInterval(
        id: 'pc',
        deviceId: 'pc',
        source: 'web:youtube.com',
        start: DateTime.utc(2026, 11, 10, 10),
        end: DateTime.utc(2026, 11, 10, 10, 10),
      ),
      UsageInterval(
        id: 'phone',
        deviceId: 'phone',
        source: 'android:youtube',
        start: DateTime.utc(2026, 11, 10, 10, 5),
        end: DateTime.utc(2026, 11, 10, 10, 15),
      ),
      UsageInterval(
        id: 'social',
        deviceId: 'phone',
        source: 'android:social',
        start: DateTime.utc(2026, 11, 10, 9),
        end: DateTime.utc(2026, 11, 10, 9, 8),
      ),
    ]) {
      await store.putUsage(interval);
    }
    await controller.reloadUsage();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('Social'), findsNothing);
    await navigate(tester, 2);
    expect(find.text('2 min left today'), findsOneWidget);
    expect(find.text('Social'), findsOneWidget);
    await controller.deleteRule('social');
    await tester.pumpAndSettle();
    expect(
      find.text('15 min left today'),
      findsOneWidget,
      reason: 'The overlapping YouTube minutes must count once',
    );
  });

  testWidgets('a rule card shows the limit of the day', (tester) async {
    // 19 December 2026 is a Saturday, the 21st a Monday.
    var now = DateTime.utc(2026, 12, 19, 10);
    final (controller, store) = await open(clock: () => now);
    await controller.setTimezone('Asia/Jakarta');
    await controller.saveRule(
      ActivityRule(
        id: 'youtube',
        name: 'YouTube',
        dailyMinutes: 30,
        weekendMinutes: 120,
        sources: ['web:youtube.com'],
      ),
    );
    Future<void> usedToday() async {
      await store.putUsage(
        UsageInterval(
          id: 'pc-${now.day}',
          deviceId: 'pc',
          source: 'web:youtube.com',
          start: now.subtract(const Duration(minutes: 20)),
          end: now,
        ),
      );
      await controller.reloadUsage();
    }

    await usedToday();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 2);
    expect(find.text('1 hr 40 min left today'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(20 / 120, 0.001));
    now = DateTime.utc(2026, 12, 21, 10);
    await usedToday();
    await tester.pumpAndSettle();
    expect(find.text('10 min left today'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      closeTo(20 / 30, 0.001),
    );
  });

  testWidgets('timer-only previews show no build label or setup prompt', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    expect(find.textContaining('Preview build'), findsNothing);
    expect(find.textContaining('Finish setup'), findsNothing);
  });

  testWidgets(
    'approved Focus layout stays minimal and follows the appearance',
    (tester) async {
      final (controller, _) = await open();
      for (final (name, size, mode) in [
        ('desktop', const Size(400, 560), ThemeMode.light),
        ('mobile', const Size(390, 844), ThemeMode.light),
        ('desktop-dark', const Size(400, 560), ThemeMode.dark),
        ('mobile-dark', const Size(390, 844), ThemeMode.dark),
        ('desktop-wide', const Size(1200, 900), ThemeMode.light),
      ]) {
        viewport(tester, size);
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('screen'),
            child: GrindsetApp(controller: controller, themeMode: mode),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Grindset'), findsOneWidget);
        expect(find.text('Lock in'), findsOneWidget);
        expect(find.text('25:00'), findsOneWidget);
        expect(find.text('Focused'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(FocusScreen),
            matching: find.text('Activity'),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const ValueKey('screen')),
          matchesGoldenFile('goldens/$name.png'),
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        if (name.startsWith('mobile')) {
          await tester.tap(find.text('Lock in'));
          await tester.pump(const Duration(seconds: 2));
          await expectLater(
            find.byKey(const ValueKey('screen')),
            matchesGoldenFile('goldens/$name-breathing.png'),
          );
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }
        if (name == 'mobile') {
          await tester.tap(find.byTooltip('More options'));
          await tester.pumpAndSettle();
          await expectLater(
            find.byKey(const ValueKey('screen')),
            matchesGoldenFile('goldens/mobile-menu.png'),
          );
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }
      }
    },
  );

  testWidgets('active focus previews show an unadorned countdown', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    now = now.add(const Duration(minutes: 7));
    for (final (name, size) in [
      ('desktop-focus', const Size(400, 560)),
      ('mobile-focus', const Size(390, 844)),
    ]) {
      viewport(tester, size);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('screen'),
          child: GrindsetApp(
            controller: controller,
            themeMode: ThemeMode.light,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('18:00'), findsOneWidget);
      expect(find.text('7 min'), findsNothing);
      expect(find.byTooltip('More options'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('screen')),
        matchesGoldenFile('goldens/$name.png'),
      );
    }
  });

  testWidgets('Appearance switches light and dark and is remembered', (
    tester,
  ) async {
    final (controller, store) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('appearance'),
        child: GrindsetApp(controller: controller),
      ),
    );
    await navigate(tester, 4);
    await tester.ensureVisible(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.dark,
    );
    expect(await store.setting('theme'), 'dark');
    await expectLater(
      find.byKey(const ValueKey('appearance')),
      matchesGoldenFile('goldens/mobile-appearance-dark.png'),
    );
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.light,
    );
    expect(await store.setting('theme'), 'light');
  });

  testWidgets(
    'an app in Activity can be limited in one tap, and limits add up',
    (tester) async {
      final now = DateTime.utc(2026, 11, 10, 10);
      final (controller, store) = await open(clock: () => now);
      await store.putUsage(
        UsageInterval(
          id: 'yt',
          deviceId: controller.deviceId,
          source: 'web:youtube.com',
          start: now.subtract(const Duration(seconds: 30)),
          end: now,
        ),
      );
      await controller.reloadUsage();
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await navigate(tester, 1);
      await tester.tap(find.byTooltip('Limit YouTube'));
      await tester.pumpAndSettle();
      expect(find.text('Limit YouTube'), findsOneWidget);
      await tester.ensureVisible(find.text('Save rule'));
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      final rule = controller.rules.single;
      expect(rule.name, 'YouTube');
      expect(rule.dailyMinutes, 30);
      expect(
        rule.sources,
        containsAll(['web:youtube.com', 'android:com.google.android.youtube']),
      );
      // Once limited, the button is gone.
      await navigate(tester, 1);
      expect(find.byTooltip('Limit YouTube'), findsNothing);
      // 30 seconds used still leaves the whole allowance.
      await navigate(tester, 2);
      expect(find.text('30 min left today'), findsOneWidget);
    },
  );

  testWidgets(
    'Lock in starts with a calm minute that can be skipped or cancelled',
    (tester) async {
      var now = DateTime.utc(2026, 11, 10, 10);
      final (controller, _) = await open(clock: () => now);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(find.text('Breathe in'), findsOneWidget);
      expect(find.text('Focus starts in 1:00'), findsOneWidget);
      expect(controller.session, isNull);
      now = now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Breathe out'), findsOneWidget);
      expect(find.text('Focus starts in 0:55'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Lock in'), findsOneWidget);
      // A cancelled minute never starts a session later.
      await tester.pump(const Duration(seconds: 61));
      expect(controller.session, isNull);

      await tester.tap(find.text('Lock in'));
      await tester.pump();
      await tester.tap(find.text('Start now'));
      await tester.pumpAndSettle();
      expect(controller.session?.focusing(controller.now), isTrue);
      expect(find.text('End session'), findsOneWidget);
    },
  );

  testWidgets('pressing Lock in twice at once starts one calm minute', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    Future<void> pass(int seconds) async {
      for (var i = 0; i < seconds; i++) {
        now = now.add(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
    }

    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.tap(find.text('Lock in'));
    await tester.tap(find.text('Lock in'));
    await tester.pump();
    await pass(61);
    expect(controller.session?.focusing(now), isTrue);
    await pass(3);
    expect(tester.takeException(), isNull);

    await controller.endSession();
    await tester.pump();
    await tester.tap(find.text('Lock in'));
    await tester.pump();
    await pass(3);
    expect(find.byType(BreathingScreen), findsOneWidget);
    expect(controller.session?.running(now), isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
  });

  group('a session finished elsewhere during the calm minute', () {
    late DateTime now;
    late AppController controller;
    final changes = ValueNotifier(0);

    Future<void> lockIn(WidgetTester tester) async {
      now = DateTime.utc(2026, 11, 10, 10);
      (controller, _) = await open(clock: () => now);
      await controller.setPreferredMinutes(SessionPhase.focus, 50);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        GrindsetApp(controller: controller, changes: changes),
      );
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(find.byType(BreathingScreen), findsOneWidget);
    }

    Future<void> receive(WidgetTester tester, FocusSession session) async {
      controller.session = session;
      controller.history = [session];
      changes.value++;
      await tester.pump();
    }

    FocusSession focus(DateTime start, DateTime end) => FocusSession(
      id: 'elsewhere',
      phase: SessionPhase.focus,
      start: start,
      end: end,
    );
    FocusSession finished() => focus(
      now.subtract(const Duration(minutes: 51)),
      now.subtract(const Duration(minutes: 1)),
    );

    Future<void> neverOffersABreak(WidgetTester tester) async {
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text('Start break'), findsNothing);
      }
    }

    void focusing(int minutes) {
      final session = controller.session!;
      expect(session.id, isNot('elsewhere'));
      expect(session.phase, SessionPhase.focus);
      expect(session.end.difference(session.start), Duration(minutes: minutes));
    }

    testWidgets('does not turn it into a break', (tester) async {
      await lockIn(tester);
      await receive(tester, finished());
      now = now.add(const Duration(seconds: 60));
      await tester.pump(const Duration(seconds: 60));
      expect(find.text('Start break'), findsNothing);
      await neverOffersABreak(tester);
      focusing(50);
    });

    testWidgets('does not change what Start now starts', (tester) async {
      await lockIn(tester);
      await receive(tester, finished());
      await tester.tap(find.text('Start now'));
      await neverOffersABreak(tester);
      focusing(50);

      // Once that session is done, the break is offered as usual.
      now = now.add(const Duration(minutes: 50));
      changes.value++;
      await tester.pumpAndSettle();
      expect(find.text('Start break'), findsOneWidget);
    });

    testWidgets('gives the normal offer after Cancel', (tester) async {
      await lockIn(tester);
      await receive(tester, finished());
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Start break'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
      expect(controller.session!.id, 'elsewhere');
    });

    testWidgets('is left alone when it still runs', (tester) async {
      await lockIn(tester);
      await receive(tester, focus(now, now.add(const Duration(minutes: 25))));
      now = now.add(const Duration(seconds: 60));
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(controller.session!.id, 'elsewhere');
      expect(find.text('End session'), findsOneWidget);
    });
  });

  group('a calm minute on a sleeping phone', () {
    final pressed = DateTime.utc(2026, 11, 10, 10);
    final due = pressed.add(const Duration(minutes: 1));
    late DateTime now;
    late AppController controller;
    late LocalStore store;

    Future<void> lockIn(WidgetTester tester, {int minutes = 25}) async {
      now = pressed;
      (controller, store) = await open(clock: () => now);
      await controller.setPreferredMinutes(SessionPhase.focus, minutes);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(find.byType(BreathingScreen), findsOneWidget);
    }

    /// The minute's timer ends when the clock is [after] past the press.
    Future<void> endMinute(WidgetTester tester, Duration after) async {
      now = pressed.add(after);
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
    }

    testWidgets('ends late: the session counts from when it was due', (
      tester,
    ) async {
      await lockIn(tester, minutes: 50);
      await endMinute(tester, const Duration(minutes: 26));
      final session = controller.session!;
      expect(session.start, due);
      expect(session.end, due.add(const Duration(minutes: 50)));
      expect(session.remaining(now), const Duration(minutes: 25));
      expect(find.text('End session'), findsOneWidget);
    });

    testWidgets('has long passed when the phone wakes: no more waiting', (
      tester,
    ) async {
      await lockIn(tester);
      await tester.pump(const Duration(seconds: 10));
      now = pressed.add(const Duration(minutes: 20));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.session?.start, due);
      expect(find.byType(BreathingScreen), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('End session'), findsOneWidget);
    });

    testWidgets('ends after the whole session: it is saved as finished', (
      tester,
    ) async {
      await lockIn(tester);
      await endMinute(tester, const Duration(hours: 2));
      final session = controller.session!;
      expect(session.start, due);
      expect(session.end, due.add(const Duration(minutes: 25)));
      expect(controller.history.single.id, session.id);
      expect(
        await tester.runAsync(
          () => store.customSelect('SELECT id FROM sessions').get(),
        ),
        hasLength(1),
      );
      expect(controller.focusedToday, const Duration(minutes: 25));
      expect(
        controller.earnedToday,
        25 ~/ controller.focusPerEarnedMinute,
      );
      expect(controller.earnedToday, greaterThan(0));
      expect(find.text('Focus done'), findsOneWidget);
      expect(find.text('Start break'), findsOneWidget);
      expect(find.text('End session'), findsNothing);
    });

    testWidgets('ends on time: the session starts then', (tester) async {
      await lockIn(tester);
      await endMinute(tester, const Duration(minutes: 1));
      expect(controller.session!.start, due);
      expect(controller.session!.remaining(now), const Duration(minutes: 25));
    });

    testWidgets('Start now starts at once', (tester) async {
      await lockIn(tester);
      now = pressed.add(const Duration(seconds: 10));
      await tester.tap(find.text('Start now'));
      await tester.pumpAndSettle();
      expect(controller.session!.start, now);
      expect(controller.session!.remaining(now), const Duration(minutes: 25));
    });

    testWidgets('never starts in the future when the clock goes back', (
      tester,
    ) async {
      await lockIn(tester);
      await endMinute(tester, const Duration(hours: -1));
      expect(controller.session!.start, now);
      expect(controller.session!.focusing(now), isTrue);
    });

    testWidgets('ends late: a session running elsewhere is left alone', (
      tester,
    ) async {
      await lockIn(tester);
      final elsewhere = FocusSession(
        id: 'elsewhere',
        phase: SessionPhase.focus,
        start: pressed.add(const Duration(minutes: 20)),
        end: pressed.add(const Duration(minutes: 45)),
      );
      controller.session = elsewhere;
      controller.history = [elsewhere];
      await endMinute(tester, const Duration(minutes: 26));
      expect(controller.session, elsewhere);
      expect(controller.history, [elsewhere]);
    });

    testWidgets('a break starts now, also after a late Lock in', (
      tester,
    ) async {
      await lockIn(tester);
      await endMinute(tester, const Duration(hours: 2));
      now = now.add(const Duration(minutes: 3));
      await tester.tap(find.text('Start break'));
      await tester.pumpAndSettle();
      expect(controller.session!.phase, SessionPhase.rest);
      expect(controller.session!.start, now);
    });
  });

  group('keeping the phone awake for the calm minute', () {
    late List<MethodCall> calls;
    late AppController controller;

    Future<void> show(
      WidgetTester tester, {
      required bool android,
      bool fails = false,
    }) async {
      calls = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(NativeTracker.channel, (call) async {
        if (call.method != 'keepAwake' && call.method != 'letSleep') return null;
        calls.add(call);
        if (fails) throw PlatformException(code: 'ANDROID_RUNTIME_FAILED');
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(NativeTracker.channel, null),
      );
      final store = LocalStore.memory();
      controller = AppController(
        store: store,
        tracker: _PlatformTracker(android: android),
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      controller.onboarded = true;
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
    }

    List<String> methods() => [for (final call in calls) call.method];

    testWidgets('Android is asked once per Lock in, with a limit', (
      tester,
    ) async {
      await show(tester, android: true);
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(methods(), ['keepAwake']);
      expect(calls.single.arguments, {'ms': 90000});
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(controller.session, isNotNull);
      expect(methods(), ['keepAwake']);
    });

    testWidgets('Cancel starts nothing and lets the phone sleep again', (
      tester,
    ) async {
      await show(tester, android: true);
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(methods(), ['keepAwake', 'letSleep']);
      await tester.pump(const Duration(seconds: 61));
      expect(controller.session, isNull);
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(methods(), ['keepAwake', 'letSleep', 'keepAwake']);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
    });

    testWidgets('Windows is never asked', (tester) async {
      await show(tester, android: false);
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(controller.session, isNotNull);
      expect(calls, isEmpty);
    });

    testWidgets('Lock in works when Android refuses', (tester) async {
      await show(tester, android: true, fails: true);
      await tester.tap(find.text('Lock in'));
      await tester.pump();
      expect(calls, hasLength(1));
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(controller.session?.focusing(controller.now), isTrue);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  testWidgets('the calm minute keeps going on other tabs and then starts', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    Future<void> wait(int seconds) async {
      now = now.add(Duration(seconds: seconds));
      await tester.pump(Duration(seconds: seconds));
    }

    Future<void> tab(int page) async {
      await tester.tap(find.byKey(ValueKey('nav-$page')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.tap(find.text('Lock in'));
    await tester.pump();
    await wait(20);
    await tab(2);
    await wait(10);
    await tab(0);
    expect(find.text('Focus starts in 0:30'), findsOneWidget);
    // It finishes while on another tab, and the session starts anyway.
    await tab(1);
    await wait(30);
    await tester.pumpAndSettle();
    expect(controller.session?.focusing(controller.now), isTrue);
    await tab(0);
    expect(find.text('End session'), findsOneWidget);
  });

  testWidgets(
    'the Focus page shows Lock hours and warnings that lead to fixes',
    (tester) async {
      var now = DateTime.utc(2026, 11, 10, 7);
      final (controller, store) = await open(clock: () => now);
      controller.trackingEnabled = true;
      await controller.saveRule(
        ActivityRule(
          id: 'v',
          name: 'YouTube',
          sources: ['web:youtube.com'],
          dailyMinutes: 30,
        ),
      );
      await store.putUsage(
        UsageInterval(
          id: 'u',
          deviceId: controller.deviceId,
          source: 'web:youtube.com',
          start: DateTime.utc(2026, 11, 10, 6),
          end: DateTime.utc(2026, 11, 10, 6, 26),
        ),
      );
      await controller.reloadUsage();
      await controller.setFocusHours([
        ScheduleWindow(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 9 * 60,
          endMinute: 17 * 60,
        ),
      ]);
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.text('Lock hours start at 9:00 AM'), findsOneWidget);
      expect(find.text('YouTube: 4 min left today'), findsOneWidget);

      now = DateTime.utc(2026, 11, 10, 10);
      await controller.refresh();
      await tester.pumpAndSettle();
      // Lock hours lock apps, but focus is still a timer you start.
      expect(find.text('Lock hours until 5:00 PM'), findsOneWidget);
      expect(find.text('1 rule is locked now'), findsOneWidget);
      expect(find.text('1 app or site shut'), findsOneWidget);
      expect(find.text('Lock in'), findsOneWidget);

      // A break stops blocking here, so the status says so instead.
      await controller.recordUnlock('take a break', 'Lunch', takeBreak: true);
      await tester.pumpAndSettle();
      expect(find.text('On a break'), findsOneWidget);
      await controller.endBreak();
      await tester.pumpAndSettle();
      expect(find.text('1 rule is locked now'), findsOneWidget);

      await tester.tap(find.text('YouTube: 4 min left today'));
      await tester.pumpAndSettle();
      expect(find.text('Lock hours: on'), findsOneWidget);
    },
  );

  group('the Focus page says shut only when it is', () {
    late AppController controller;
    late DateTime now;
    Future<void> lockHours(WidgetTester tester, {NativeTracker? tracker}) async {
      now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      controller = AppController(
        store: store,
        tracker: tracker ?? NativeTracker(),
        clock: () => now,
      );
      final shown = controller;
      addTearDown(() async {
        shown.dispose();
        await store.close();
      });
      await controller.initialize(poll: false);
      controller.onboarded = true;
      controller.trackingEnabled = true;
      controller.windowsForegroundEventsActive = true;
      await controller.saveRule(
        ActivityRule(
          id: 'v',
          name: 'Video',
          sources: ['web:youtube.com', 'web:twitch.tv'],
        ),
      );
      await controller.setFocusHours([
        ScheduleWindow(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 9 * 60,
          endMinute: 17 * 60,
        ),
      ]);
      controller.history = [
        FocusSession(
          id: 'earlier',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 9),
        ),
      ];
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
    }

    Future<void> rebuild(WidgetTester tester) async {
      await controller.reloadUsage();
      await tester.pumpAndSettle();
    }

    final lockLine = find.textContaining(RegExp(r'(app or|apps and) sites? '));
    void listed() => expect(find.byType(SourceIcon), findsNWidgets(2));

    testWidgets('during a break', (tester) async {
      await lockHours(tester);
      expect(find.text('2 apps and sites shut'), findsOneWidget);
      expect(find.text('1 rule is locked now'), findsOneWidget);
      await controller.recordUnlock('take a break', 'Lunch', takeBreak: true);
      await rebuild(tester);
      expect(find.text('On a break'), findsOneWidget);
      expect(lockLine, findsNothing);
      listed();
      await controller.endBreak();
      await rebuild(tester);
      expect(find.text('2 apps and sites shut'), findsOneWidget);
      // Without earned minutes a break opens nothing.
      controller.history = [];
      await controller.recordUnlock('take a break', 'Lunch', takeBreak: true);
      await rebuild(tester);
      expect(find.text('2 apps and sites shut'), findsOneWidget);
    });

    testWidgets('with tracking off', (tester) async {
      await lockHours(tester);
      controller.trackingEnabled = false;
      await rebuild(tester);
      expect(find.textContaining('locked now'), findsNothing);
      expect(
        find.text('Tracking is off, so nothing is locked'),
        findsOneWidget,
      );
      expect(lockLine, findsNothing);
      listed();
    });

    testWidgets('while a session is paused', (tester) async {
      await lockHours(tester);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      now = now.add(const Duration(minutes: 5));
      await controller.pauseSession();
      await rebuild(tester);
      expect(find.text('Focus paused'), findsOneWidget);
      expect(find.text('apps stay shut'), findsOneWidget);
      controller.trackingEnabled = false;
      await rebuild(tester);
      expect(find.text('Focus paused'), findsOneWidget);
      expect(find.text('apps stay shut'), findsNothing);
      expect(lockLine, findsNothing);
      controller.trackingEnabled = true;
      await controller.recordUnlock('take a break', 'Lunch', takeBreak: true);
      await rebuild(tester);
      expect(find.text('apps stay shut'), findsNothing);
      listed();
    });

    testWidgets('while one site is open for a few minutes', (tester) async {
      await lockHours(tester);
      controller.passes = {
        'web:youtube.com': now.add(const Duration(minutes: 5)),
      };
      await rebuild(tester);
      expect(find.text('1 app or site shut'), findsOneWidget);
      listed();
    });

    testWidgets('on Android, which blocks apps but not sites', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        NativeTracker.channel,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(NativeTracker.channel, null),
      );
      await lockHours(tester, tracker: _AndroidTracker());
      controller.backgroundTrackingRunning = true;
      controller.androidBlockingEnabled = true;
      await rebuild(tester);
      expect(lockLine, findsNothing);
      expect(
        find.text('Nothing is locked on this device now'),
        findsOneWidget,
      );
      await controller.saveRule(
        ActivityRule(id: 'g', name: 'Game', sources: ['android:com.game.one']),
      );
      await rebuild(tester);
      expect(find.text('1 rule is locked now'), findsOneWidget);
      controller.androidBlockingEnabled = false;
      await rebuild(tester);
      expect(
        find.text('Nothing is locked on this device now'),
        findsOneWidget,
      );
    });
  });

  group('Activity rows', () {
    Future<void> showActivity(
      WidgetTester tester,
      Size size, {
      double text = 1,
    }) async {
      final (controller, store) = await open();
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          dailyMinutes: 60,
        ),
      );
      for (final (source, minutes) in [
        ('web:youtube.com', 95),
        ('web:instagram.com', 72),
        ('windows:setup.tmp', 30),
      ]) {
        await store.putUsage(
          UsageInterval(
            id: source,
            deviceId: controller.deviceId,
            source: source,
            start: DateTime.utc(2026, 11, 10, 7),
            end: DateTime.utc(2026, 11, 10, 7).add(Duration(minutes: minutes)),
          ),
        );
      }
      await controller.reloadUsage();
      viewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      await navigate(tester, 1);
      await tester.ensureVisible(find.text('Instagram'));
      await tester.pumpAndSettle();
    }

    Finder button(String tooltip) => find.descendant(
      of: find.byTooltip(tooltip),
      matching: find.byType(TextButton),
    );
    const tooltips = [
      'Sessions in YouTube today',
      'Edit Video',
      'Limit Instagram',
    ];

    for (final width in [320.0, 360.0, 390.0, 599.0]) {
      for (final text in [1.0, 2.0]) {
        testWidgets('line up with the bar at ${width.toInt()} px '
            'with ${(text * 100).toInt()}% text', (tester) async {
          await showActivity(tester, Size(width, 800), text: text);
          expect(tester.takeException(), isNull);
          for (final tooltip in tooltips) {
            final size = tester.getSize(button(tooltip));
            expect(size.width, greaterThanOrEqualTo(48));
            expect(size.height, greaterThanOrEqualTo(48));
          }
          final bar = tester.getRect(find.byType(LinearProgressIndicator).first);
          expect(bar.width, greaterThan(width - 100));
          for (final label in ['Edit', 'Limit']) {
            expect(
              tester.getRect(find.text(label)).right,
              closeTo(bar.right, .01),
            );
          }
          final time = tester.getRect(find.text('1 hr 35 min').last);
          expect(time.top, greaterThan(bar.bottom));
          if (text == 1) {
            final name = tester.getRect(find.text('YouTube'));
            expect(time.left, closeTo(bar.left, .01));
            expect(name.left, closeTo(bar.left, .01));
            expect(
              time.center.dy,
              closeTo(tester.getRect(find.text('Edit')).center.dy, 1),
            );
            expect(
              tester.getRect(find.byType(SourceIcon).first).center.dy,
              closeTo((name.center.dy + time.center.dy) / 2, 2),
            );
          }
          for (final name in ['YouTube', 'Instagram']) {
            expect(
              tester
                  .renderObject<RenderParagraph>(
                    find.descendant(
                      of: find.text(name),
                      matching: find.byType(RichText),
                    ),
                  )
                  .didExceedMaxLines,
              isFalse,
            );
          }
          await tester.tapAt(
            tester.getRect(find.text('Edit')).centerRight - const Offset(1, 0),
          );
          await tester.pumpAndSettle();
          expect(find.text('Edit rule'), findsOneWidget);
        });
      }
    }

    testWidgets('keep the buttons beside the name in wide windows', (
      tester,
    ) async {
      await showActivity(tester, const Size(600, 800));
      final bar = tester.getRect(find.byType(LinearProgressIndicator).first);
      final edit = tester.getRect(button('Edit Video'));
      expect(edit.left, greaterThan(bar.right));
      expect(edit.top, lessThan(bar.top));
      // Two buttons, one and none: every bar ends at the same place.
      final bars = find.byType(LinearProgressIndicator);
      expect(bars, findsNWidgets(3));
      for (var i = 1; i < 3; i++) {
        expect(tester.getRect(bars.at(i)).right, closeTo(bar.right, .01));
      }
      expect(tester.getRect(button('Limit Instagram')).left, edit.left);
    });
  });

  testWidgets('with no earned minutes left, Settings asks before turning '
      'earned time or the pause off', (tester) async {
    final (controller, _) = await open();
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.setUnlockPause(30);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 4);
    final off = find.descendant(
      of: find.byKey(const ValueKey('unlock-pause')),
      matching: find.text('Off'),
    );
    await tester.ensureVisible(off);
    await tester.pumpAndSettle();
    await tester.tap(off);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Blocking is on while no earned time is left.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Never mind'));
    await tester.pumpAndSettle();
    expect(controller.unlockPause, 30);

    final earned = find.descendant(
      of: find.byKey(const ValueKey('earned-time')),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(earned);
    await tester.pumpAndSettle();
    await tester.tap(earned);
    await tester.pumpAndSettle();
    expect(find.text('Why do you need this?'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Holiday',
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.tap(find.byKey(const ValueKey('unlock-continue')));
    await tester.pumpAndSettle();
    expect(controller.earnedTimeEnabled, isFalse);
  });

  testWidgets('first launch walks through onboarding once', (tester) async {
    final (controller, store) = await open();
    controller.onboarded = false;
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('Less scrolling.\nMore done.'), findsOneWidget);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('YouTube'));
    await tester.tap(find.text('Reddit'));
    await tester.ensureVisible(find.text('1 hr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 hr'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
    expect(
      controller.rules.map((r) => (r.name, r.dailyMinutes, r.focusBlock)),
      unorderedEquals([('YouTube', 60, true), ('Reddit', 60, true)]),
    );
    // No permissions step here: tests do not run on Windows or Android.
    expect(find.bySemanticsLabel('Step 3 of 3'), findsOneWidget);
    await tester.tap(find.text('Start focusing'));
    await tester.pumpAndSettle();
    expect(controller.onboarded, isTrue);
    expect(await store.setting('onboarded'), 'true');
    expect(find.text('Lock in'), findsOneWidget);
  });

  testWidgets('with an account, onboarding signs in and skips picking apps', (
    tester,
  ) async {
    final (controller, _) = await open();
    var asked = 0;
    var signIn = false;
    var done = false;
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        home: Onboarding(
          controller: controller,
          onTracking: () {},
          onHaveAccount: () async {
            asked++;
            return signIn;
          },
          onDone: () => done = true,
        ),
      ),
    );
    // Closing sign-in without signing in stays on the welcome screen.
    await tester.tap(find.text('I already have an account'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('Less scrolling.\nMore done.'), findsOneWidget);

    signIn = true;
    await tester.tap(find.text('I already have an account'));
    await tester.pumpAndSettle();
    // No permissions step in tests, so the extras come next.
    expect(find.text('What pulls you away?'), findsNothing);
    expect(find.text('A few extras'), findsOneWidget);
    expect(controller.rules, isEmpty);
    await tester.tap(find.text('Start focusing'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets(
    'onboarding offers groups, and apps in a picked group are covered',
    (tester) async {
      final (controller, _) = await open();
      controller.onboarded = false;
      viewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('onboarding-screen'),
          child: GrindsetApp(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      SemanticsProperties pick(String name) => tester
          .widget<Semantics>(
            find
                .descendant(
                  of: find.byKey(ValueKey('pick-$name')),
                  matching: find.byType(Semantics),
                )
                .first,
          )
          .properties;

      await tester.tap(find.text('Instagram'));
      await tester.tap(find.text('YouTube'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Social media'));
      await tester.pumpAndSettle();
      // Instagram is part of Social media now: shown included, not a second rule.
      expect(pick('Instagram').selected, isTrue);
      expect(pick('Instagram').enabled, isFalse);
      expect(pick('TikTok').selected, isTrue);
      expect(pick('YouTube').enabled, isTrue);
      expect(pick('Instagram').label, 'Instagram, in Social media');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pick-Instagram')),
          matching: find.text('in Social media'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pick-YouTube')),
          matching: find.textContaining('in '),
        ),
        findsNothing,
      );
      expect(find.text('Limit 1 group and 1 app'), findsOneWidget);
      expect(
        find.text('Apps in a group you picked share its limit.'),
        findsOneWidget,
      );
      await expectLater(
        find.byKey(const ValueKey('onboarding-screen')),
        matchesGoldenFile('goldens/mobile-onboarding-groups.png'),
      );

      await tester.tap(find.byKey(const ValueKey('onboarding-next')));
      await tester.pumpAndSettle();
      expect(
        controller.rules.map((r) => (r.name, r.dailyMinutes)),
        unorderedEquals([('Social media', 30), ('YouTube', 30)]),
      );
      final social = controller.rules.firstWhere(
        (r) => r.name == 'Social media',
      );
      expect(
        social.sources,
        containsAll(['web:instagram.com', 'web:tiktok.com']),
      );
    },
  );

  Future<void> openAppPicker(
    WidgetTester tester,
    AppController controller,
  ) async {
    controller.onboarded = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
  }

  Future<void> chooseAllowance(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('onboarding says picked apps open only on earned time', (
    tester,
  ) async {
    final (controller, _) = await open();
    viewport(tester, const Size(390, 844));
    await openAppPicker(tester, controller);
    expect(
      find.text(
        'Tap the ones that eat your time. They open only on time you earn by focusing: 5 minutes of focus earns 1.',
      ),
      findsOneWidget,
    );
    await chooseAllowance(tester, 'None');
    expect(
      find.text('No daily limit. They still open only on time you earn.'),
      findsOneWidget,
    );
    await chooseAllowance(tester, '30 min');
    expect(
      find.text(
        'Each app gets at most this much a day, and each group this much for all its apps. Change it later in Rules.',
      ),
      findsOneWidget,
    );
    expect(controller.earnedTimeEnabled, isTrue);

    await controller.setEarnedTime(enabled: true, focusMinutes: 1);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Tap the ones that eat your time. They open only on time you earn by focusing: 1 minute of focus earns 1.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('onboarding keeps its words when earned time is off', (
    tester,
  ) async {
    final (controller, _) = await open();
    await controller.setEarnedTime(enabled: false, focusMinutes: 5);
    viewport(tester, const Size(390, 844));
    await openAppPicker(tester, controller);
    expect(
      find.text(
        'Tap the ones that eat your time. They are blocked while you focus.',
      ),
      findsOneWidget,
    );
    await chooseAllowance(tester, 'None');
    expect(find.text('Only blocked while you focus.'), findsOneWidget);
    await chooseAllowance(tester, '30 min');
    expect(
      find.text(
        'Each app gets this much a day, and each group this much for all its apps. Change it later in Rules.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the app picker fits small screens and larger text', (
    tester,
  ) async {
    final (controller, _) = await open();
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final size in const [
      Size(360, 640),
      Size(390, 844),
      Size(840, 640),
      Size(1280, 800),
    ]) {
      for (final scale in const [1.0, 1.3]) {
        viewport(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await openAppPicker(tester, controller);
        expect(find.textContaining('of focus earns 1.'), findsOneWidget);
        for (final (label, detail) in const [
          ('None', 'No daily limit. They still open only on time you earn.'),
          ('30 min', 'Each app gets at most this much a day'),
        ]) {
          await chooseAllowance(tester, label);
          await tester.ensureVisible(find.textContaining(detail));
          await tester.pumpAndSettle();
          final text = tester.getRect(find.textContaining(detail));
          expect(text.left, greaterThanOrEqualTo(0));
          expect(text.right, lessThanOrEqualTo(size.width));
          // The button is under the list, or beside it in the wide layout.
          final next = tester.getRect(
            find.byKey(const ValueKey('onboarding-next')),
          );
          expect(
            text.bottom <= next.top || text.left >= next.right,
            isTrue,
            reason: '$size at $scale',
          );
          expect(text.bottom, lessThanOrEqualTo(size.height));
        }
        expect(tester.takeException(), isNull, reason: '$size at $scale');
      }
    }
  });

  testWidgets('onboarding uses a two-column card in wide windows', (
    tester,
  ) async {
    final (controller, _) = await open();
    controller.onboarded = false;
    viewport(tester, const Size(1280, 800));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('onboarding-screen'),
        child: GrindsetApp(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Less scrolling.\nMore done.'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('onboarding-screen')),
      matchesGoldenFile('goldens/desktop-onboarding-welcome.png'),
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('YouTube'));
    await tester.tap(find.text('Social media'));
    await tester.pumpAndSettle();
    expect(find.text('Limit 1 group and 1 app'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('onboarding-next'))).height,
      lessThan(54),
    );
    await expectLater(
      find.byKey(const ValueKey('onboarding-screen')),
      matchesGoldenFile('goldens/desktop-onboarding-groups.png'),
    );
  });

  test(
    'onboarding is skipped for people who already set Grindset up',
    () async {
      Future<bool> onboardedWith(Map<String, String> settings) async {
        final store = LocalStore.memory();
        for (final e in settings.entries) {
          await store.saveSetting(e.key, e.value);
        }
        final controller = AppController(
          store: store,
          tracker: NativeTracker(),
        );
        await controller.initialize(poll: false);
        final result = controller.onboarded;
        controller.dispose();
        await store.close();
        return result;
      }

      expect(await onboardedWith({}), isFalse);
      expect(await onboardedWith({'tracking_enabled': 'true'}), isTrue);
      expect(await onboardedWith({'cloud_owner': 'someone'}), isTrue);
      expect(await onboardedWith({'onboarded': 'true'}), isTrue);
    },
  );

  testWidgets('Activity shows other devices, together or one at a time', (
    tester,
  ) async {
    final (controller, store) = await open();
    late SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
    });
    final cloud = CloudSync(client: client, store: store)
      ..devices = [
        {'id': controller.deviceId, 'label': 'Windows device'},
        {'id': 'phone', 'label': 'Android device'},
      ];
    addTearDown(() async {
      await cloud.close();
      await tester.runAsync(client.dispose);
    });
    UsageInterval use(
      String id,
      String device,
      String source,
      int from,
      int to,
    ) => UsageInterval(
      id: id,
      deviceId: device,
      source: source,
      start: DateTime.utc(2026, 11, 10, 9, from),
      end: DateTime.utc(2026, 11, 10, 9, to),
    );
    // YouTube on the PC 9:00-9:20 and on the phone 9:10-9:30: 30 min, not 40.
    await store.putUsage(
      use('a', controller.deviceId, 'web:youtube.com', 0, 20),
    );
    await store.putUsage(
      use('b', 'phone', 'android:com.google.android.youtube', 10, 30),
    );
    await store.putUsage(use('c', 'phone', 'android:com.whatsapp', 40, 45));
    await controller.reloadUsage();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller, cloud: cloud));
    await tester.pumpAndSettle();
    await navigate(tester, 1);
    expect(find.text('Today on all devices'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('30 min'), findsOneWidget);
    expect(find.text('35 min'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('activity-device-phone')));
    await tester.pumpAndSettle();
    expect(find.text('Today on Android device'), findsOneWidget);
    expect(find.text('20 min'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);

    await tester.tap(find.text('This device'));
    await tester.pumpAndSettle();
    expect(find.text('Today on this device'), findsOneWidget);
    expect(find.text('WhatsApp'), findsNothing);

    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Your day on this device'), findsOneWidget);
    expect(
      find.bySemanticsLabel('YouTube, 9:00 AM – 9:20 AM, 20 min'),
      findsOneWidget,
    );
    await tester.tap(find.text('All devices'));
    await tester.pumpAndSettle();
    expect(find.text('Your day on all devices'), findsOneWidget);
    expect(
      find.bySemanticsLabel('YouTube, 9:00 AM – 9:30 AM, 30 min'),
      findsOneWidget,
    );

    await tester.tap(find.text('Weekly insights'));
    await tester.pumpAndSettle();
    expect(find.text('This week on all devices'), findsOneWidget);
    expect(find.textContaining('All devices · Last 7'), findsOneWidget);
    expect(find.textContaining('WhatsApp'), findsWidgets);
    await tester.tap(find.text('This device'));
    await tester.pumpAndSettle();
    expect(find.text('This week on this device'), findsOneWidget);
    expect(find.textContaining('WhatsApp'), findsNothing);
  });

  // Source: review fix 2. "Focused on all devices" only where one of several
  // devices is picked; otherwise the figure is labelled Focused.
  testWidgets('Weekly insights says focus spans all devices only when one of '
      'several is picked', (tester) async {
    final (controller, store) = await open();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 1);
    await tester.tap(find.text('Weekly insights'));
    await tester.pumpAndSettle();
    expect(find.text('This week on this device'), findsOneWidget);
    expect(find.text('Focused'), findsOneWidget);
    expect(find.text('Focused on all devices'), findsNothing);

    late SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
        'https://fixture.supabase.co',
        'public-test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
    });
    final cloud = CloudSync(client: client, store: store)
      ..devices = [
        {'id': controller.deviceId, 'label': 'Windows device'},
        {'id': 'phone', 'label': 'Android device'},
      ];
    addTearDown(() async {
      await cloud.close();
      await tester.runAsync(client.dispose);
    });
    await tester.pumpWidget(GrindsetApp(controller: controller, cloud: cloud));
    await tester.pumpAndSettle();
    expect(find.text('This week on all devices'), findsOneWidget);
    expect(find.text('Focused'), findsOneWidget);
    expect(find.text('Focused on all devices'), findsNothing);
    for (final key in [
      'activity-device-phone',
      'activity-device-${controller.deviceId}',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(find.text('Focused on all devices'), findsOneWidget);
      expect(find.text('Focused'), findsNothing);
    }
  });

  testWidgets('turning Lock hours off and on again keeps the saved times', (
    tester,
  ) async {
    final (controller, _) = await open();
    final saturday = ScheduleWindow(
      weekdays: [6],
      startMinute: 13 * 60,
      endMinute: 15 * 60,
    );
    await controller.setFocusHours([saturday]);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 2);

    await tester.tap(find.text('Lock hours: on'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Lock hours are off'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.focusHours, isEmpty);
    expect(find.text('Lock hours'), findsOneWidget);

    await tester.tap(find.text('Lock hours'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.focusHours.single.toJson(), saturday.toJson());
  });

  testWidgets('the unlock pause asks why and waits before ending early', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, _) = await open(clock: () => now);
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.setUnlockPause(30);
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    now = now.add(const Duration(minutes: 5, seconds: 20));

    await tester.tap(find.text('End session'));
    await tester.pump();
    expect(find.text('Why do you need this?'), findsOneWidget);
    expect(find.text('End this session?'), findsNothing);
    FilledButton go() => tester.widget<FilledButton>(
      find.byKey(const ValueKey('unlock-continue')),
    );
    expect(find.text('Wait 0:30'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Tutorial',
    );
    await tester.pump(const Duration(seconds: 10));
    expect(go().onPressed, isNull);
    // Leaving the app starts the wait again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 60));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Wait 0:30'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(go().onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('unlock-continue')));
    await tester.pumpAndSettle();
    expect(controller.session?.focusing(controller.now), isFalse);

    // A break, from the Focus menu while a session blocks.
    await tester.tap(find.text('Lock in'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a 15-minute break'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('unlock-reason')),
      'Lunch',
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.tap(find.text('Start break'));
    await tester.pumpAndSettle();
    // The 5 minutes focused above earned the minute the break opens it on.
    expect(controller.restrictionForSource('web:game.test'), isNull);
    const notice =
        'On a break until 10:20 AM. Rule apps open only while earned time '
        'lasts. Tap to block again.';
    expect(find.text(notice), findsOneWidget);
    await tester.tap(find.text(notice));
    await tester.pumpAndSettle();
    expect(
      controller.restrictionForSource('web:game.test'),
      'Focus session in progress',
    );

    await navigate(tester, 1);
    expect(
      find.text('Unlocked 2 times today: Tutorial, Lunch'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Windows blocking during onboarding keeps the current onboarding step',
    (tester) async {
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await controller.initialize(poll: false);
      expect(controller.onboarded, isFalse);
      viewport(tester, const Size(1024, 768));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();

      // Advance onboarding from step 0 (welcome) to step 1 (pick apps/groups).
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.text('Social media'), findsOneWidget);

      // A Windows block appears mid-onboarding, then clears.
      controller.blockedSource = 'windows:discord.exe';
      controller.blockMessage = 'Lock hours';
      await controller.reloadUsage();
      await tester.pumpAndSettle();
      expect(find.text('Not now,\nDiscord.'), findsOneWidget);

      controller.dismissBlock();
      await tester.pumpAndSettle();
      // Still on step 1, not reset back to "Get started".
      expect(find.text('Social media'), findsOneWidget);
      expect(find.text('Get started'), findsNothing);
    },
  );

  testWidgets(
    'Windows AI pass dialog closes automatically if the block clears externally',
    (tester) async {
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await controller.initialize(poll: false);
      controller.onboarded = true;
      await controller.saveRule(
        ActivityRule(
          id: 'discord',
          name: 'Discord',
          sources: ['windows:discord.exe'],
        ),
      );
      await controller.setFocusHours([
        ScheduleWindow(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 9 * 60,
          endMinute: 17 * 60,
        ),
      ]);
      controller.askAi = ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
        required source,
        required forPass,
      }) async => (allow: false, message: 'No', minutes: null);
      controller.blockedSource = 'windows:discord.exe';
      controller.blockMessage = 'Lock hours';
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Need it? Ask AI for a few minutes'));
      await tester.pumpAndSettle();
      expect(find.text('Why do you need this?'), findsOneWidget);

      // Block expires externally: dialog closes instead of remaining stranded.
      controller.dismissBlock();
      await tester.pumpAndSettle();
      expect(find.text('Why do you need this?'), findsNothing);
    },
  );

  testWidgets(
    'rejecting a timezone change in strict mode resets the displayed timezone',
    (tester) async {
      final (controller, _) = await open();
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);
      viewport(tester, const Size(1120, 900));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      await navigate(tester, 4);

      final menu = find.byType(DropdownMenu<String>);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final choice = find.text('America/New_York').last;
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();

      expect(controller.timezone, 'UTC');
      expect(
        tester.widget<DropdownMenu<String>>(menu).initialSelection,
        'UTC',
      );
      // Editable text inside DropdownMenu reverted back to UTC.
      final field = find.descendant(of: menu, matching: find.byType(TextField));
      expect(tester.widget<TextField>(field).controller?.text, 'UTC');
    },
  );

  group('the open timezone list', () {
    late AppController controller;
    final changes = ValueNotifier(0);
    final menu = find.byType(DropdownMenu<String>);
    final field = find.descendant(of: menu, matching: find.byType(TextField));

    Future<void> openList(WidgetTester tester) async {
      (controller, _) = await open();
      viewport(tester, const Size(1120, 900));
      await tester.pumpWidget(
        GrindsetApp(controller: controller, changes: changes),
      );
      await navigate(tester, 4);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
    }

    Future<void> rebuild(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        changes.value++;
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
      }
    }

    String shown(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    testWidgets('keeps its scroll position while the app rebuilds', (
      tester,
    ) async {
      await openList(tester);
      final list = tester
          .state<ScrollableState>(
            find
                .ancestor(
                  of: find.text('America/New_York').last,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      list.jumpTo(1200);
      await tester.pumpAndSettle();
      await rebuild(tester);
      expect(list.pixels, 1200);
    });

    testWidgets('keeps its arrow-key position and typed filter', (
      tester,
    ) async {
      await openList(tester);
      await tester.enterText(field, 'Asia/J');
      await tester.pumpAndSettle();
      final matches = find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.textContaining('Asia/J', findRichText: true),
      );
      expect(matches.hitTestable(), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final first = shown(tester);
      await rebuild(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final second = shown(tester);
      expect(first, startsWith('Asia/J'));
      expect(second, startsWith('Asia/J'));
      expect(second.compareTo(first), greaterThan(0));
      expect(
        find.text('America/New_York').hitTestable(),
        findsNothing,
        reason: 'The filter still applies',
      );
    });

    testWidgets('changes the timezone, and follows another device', (
      tester,
    ) async {
      await openList(tester);
      final choice = find.text('America/New_York').last;
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(controller.timezone, 'America/New_York');
      changes.value++;
      await tester.pumpAndSettle();
      expect(shown(tester), 'America/New_York');

      await controller.sharedState.receive({
        'kind': 'setting',
        'id': 'timezone',
        'revision': 9,
        'value': {'timezone': 'Asia/Tokyo'},
      });
      // Changed here just now, so the other device's value waits its turn.
      final own = (await controller.sharedState.pending()).singleWhere(
        (c) => c.id == 'timezone',
      );
      await controller.sharedState.accept(
        own,
        applied: false,
        record: {
          'kind': 'setting',
          'id': 'timezone',
          'revision': 9,
          'value': {'timezone': 'Asia/Tokyo'},
        },
      );
      await controller.reloadSharedState();
      changes.value++;
      await tester.pumpAndSettle();
      expect(shown(tester), 'Asia/Tokyo');
    });

    testWidgets('shows no message when the same timezone is chosen', (
      tester,
    ) async {
      await openList(tester);
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.setStrictMode(true);
      await tester.enterText(field, 'UTC');
      await tester.pumpAndSettle();
      final choice = find.text('UTC').hitTestable().last;
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(shown(tester), 'UTC');
      expect(
        (await controller.sharedState.pending()).where(
          (c) => c.id == 'timezone',
        ),
        isEmpty,
      );
    });
  });

  testWidgets('sub-second usage on Activity page renders without NaN errors', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 10, 10);
    final (controller, store) = await open(clock: () => now);
    await store.putUsage(
      UsageInterval(
        id: 'tiny',
        deviceId: controller.deviceId,
        source: 'windows:notepad.exe',
        start: now.subtract(const Duration(milliseconds: 400)),
        end: now,
      ),
    );
    await controller.reloadUsage();
    viewport(tester, const Size(1120, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 1);

    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator).first,
    );
    expect(bar.value, 1.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cancelling a Windows AI pass mid-request does not strand the block screen',
    (tester) async {
      final now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await controller.saveRule(
        ActivityRule(
          id: 'chat',
          name: 'Discord',
          sources: ['windows:discord.exe'],
        ),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final decision =
          Completer<({bool allow, String message, int? minutes})>();
      controller.askAi = ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
        required source,
        required forPass,
      }) => decision.future;
      controller.blockedSource = 'windows:discord.exe';
      controller.blockMessage = 'Focus session';

      viewport(tester, const Size(1120, 900));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Need it? Ask AI for a few minutes'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Quick check',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pump();
      expect(find.text('Asking AI…'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();

      var synced = 0;
      controller.onSharedChange = () => synced++;
      decision.complete((allow: true, message: 'Okay', minutes: 5));
      await tester.pumpAndSettle();
      // The yes came too late: nothing opens, and the block screen still works.
      expect(controller.blockedSource, 'windows:discord.exe');
      expect(find.text('Not now,\nDiscord.'), findsOneWidget);
      expect(controller.passes, isEmpty);
      expect(controller.unlocksToday, isEmpty);
      expect(await store.aiPasses(), isEmpty);
      expect(synced, 0);
      await tester.tap(find.text('Back to work'));
      await tester.pumpAndSettle();
      expect(controller.blockedSource, isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  for (final (how, tracker, close) in [
    (
      'going back on Android',
      _AndroidTracker.new,
      (WidgetTester tester, AppController _) => tester.binding.handlePopRoute(),
    ),
    (
      'the block ending on Windows',
      _WindowsTracker.new,
      (WidgetTester _, AppController c) async => c.dismissBlock(),
    ),
  ]) {
    testWidgets('a yes from the AI after $how grants nothing', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.channel, (_) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(NativeTracker.channel, null),
      );
      final store = LocalStore.memory();
      final alerts = _PassAlerts();
      final controller = AppController(
        store: store,
        tracker: tracker(),
        completionAlerts: alerts,
        clock: () => DateTime.utc(2026, 11, 10, 10),
      );
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await controller.initialize(poll: false);
      controller.onboarded = true;
      const source = 'web:game.test';
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: [source]),
      );
      final decision =
          Completer<({bool allow, String message, int? minutes})>();
      controller.askAi = ({
        required what,
        required because,
        required reason,
        required localTime,
        required unlocksToday,
        required source,
        required forPass,
      }) => decision.future;
      viewport(tester, const Size(1120, 900));
      if (controller.tracker.isWindows) {
        controller.blockedSource = source;
        controller.blockMessage = AppController.noEarnedTime;
      }
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      if (controller.tracker.isWindows) {
        await tester.tap(find.text('Need it? Ask AI for a few minutes'));
      } else {
        controller.requestPassFor(source);
      }
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Quick check',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pump();
      expect(find.text('Asking AI…'), findsOneWidget);
      await close(tester, controller);
      await tester.pumpAndSettle();
      expect(find.text('Why do you need this?'), findsNothing);

      var synced = 0;
      controller.onSharedChange = () => synced++;
      decision.complete((allow: true, message: 'Okay', minutes: 5));
      await tester.pumpAndSettle();
      expect(controller.passes, isEmpty);
      expect(controller.unlocksToday, isEmpty);
      expect(await store.aiPasses(), isEmpty);
      expect(alerts.shown, isEmpty);
      expect(synced, 0);
      expect(
        controller.restrictionForSource(source),
        AppController.noEarnedTime,
      );
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }

  testWidgets(
    'BlockScreen handles a zero-length span and short landscape screen without crashing or overflowing',
    (tester) async {
      final now = DateTime.utc(2026, 11, 10, 10);
      final (controller, _) = await open(clock: () => now);
      await controller.saveRule(
        ActivityRule(
          id: 'chat',
          name: 'Discord',
          sources: ['windows:discord.exe'],
        ),
      );
      controller.session = FocusSession(
        id: 'subsecond',
        phase: SessionPhase.focus,
        start: now,
        end: now.add(const Duration(milliseconds: 200)),
      );
      viewport(tester, const Size(640, 300));
      await tester.pumpWidget(
        MaterialApp(
          home: BlockScreen(
            controller: controller,
            source: 'windows:discord.exe',
            onBack: () {},
            onNeedTime: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Back to work'));
      expect(find.text('Back to work'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings enforces strict mode on browser Disconnect and keeps Earned rate action outside MergeSemantics',
    (tester) async {
      final now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await store.saveSetting('browser_pair_token', 'paired-token');
      final bridge = BrowserBridge(
        store: store,
        now: () => now,
        trackingEnabled: () => controller.trackingEnabled,
        restrictions: controller.websiteRestrictions,
      );
      controller.browserBridge = bridge;
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.setEarnedTime(enabled: true, focusMinutes: 5);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.setStrictMode(true);

      viewport(tester, const Size(1120, 900));
      await tester.pumpWidget(GrindsetApp(controller: controller));
      await tester.pumpAndSettle();
      await navigate(tester, 4);

      // Earned rate action button is not swallowed by MergeSemantics.
      final rateButton = find.byKey(const ValueKey('earned-rate'));
      expect(
        find.ancestor(of: rateButton, matching: find.byType(MergeSemantics)),
        findsNothing,
      );

      // Browser Disconnect is blocked by strict mode.
      await tester.ensureVisible(find.text('Disconnect'));
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('disconnect the browser extension'),
        findsOneWidget,
      );
      expect(await store.setting('browser_pair_token'), 'paired-token');
    },
  );

  testWidgets('turning on strict mode asks first and says it locks now', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 10, 10);
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _WindowsTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    controller.onboarded = true;
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );

    viewport(tester, const Size(1120, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await navigate(tester, 4);
    final strict = find.text('Strict mode');
    await tester.ensureVisible(strict);

    await tester.tap(strict);
    await tester.pumpAndSettle();
    expect(find.text('Turn on strict mode?'), findsOneWidget);
    expect(
      find.textContaining(
        'Blocking is on during your focus session, so strict mode locks right away.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.strictMode, isFalse);

    await tester.tap(strict);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('strict-mode-confirm')));
    await tester.pumpAndSettle();
    expect(controller.strictMode, isTrue);
    expect(
      find.text(
        'Locked during your focus session. Until then rules can only get stricter.',
      ),
      findsOneWidget,
    );
  });

  // Source: "a short line describing the study switch" under Earned time,
  // per platform, and when another app holds the shortcut.
  testWidgets('Settings says how to use the study switch on each platform', (
    tester,
  ) async {
    viewport(tester, const Size(1120, 1400));
    String? line() {
      final found = find.byKey(const ValueKey('study-switch-line'));
      return found.evaluate().isEmpty ? null : tester.widget<Text>(found).data;
    }

    Future<void> show(AppController controller) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('settings'),
          child: GrindsetApp(controller: controller),
        ),
      );
      await navigate(tester, 4);
    }

    final store = LocalStore.memory();
    final pc = AppController(store: store, tracker: _WindowsTracker());
    addTearDown(() async {
      pc.dispose();
      await store.close();
    });
    await pc.initialize(poll: false);
    pc.onboarded = true;
    await show(pc);
    expect(line(), isNull);
    pc
      ..trackingEnabled = true
      ..studyHotkeyRegistered = true;
    await show(pc);
    expect(
      line(),
      "Study switch: press Ctrl+Alt+Shift+S, or use the tray menu, so study time in YouTube and other rule apps doesn't count.",
    );
    final row = find.byKey(const ValueKey('earned-time'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await expectLater(
      row,
      matchesGoldenFile('goldens/settings-study-switch.png'),
    );
    pc.studyHotkeyRegistered = false;
    await show(pc);
    expect(
      line(),
      "Study switch: Ctrl+Alt+Shift+S is in use by another app, so use the tray menu to keep study time in YouTube and other rule apps from counting.",
    );

    final phone = AppController(
      store: LocalStore.memory(),
      tracker: _AndroidTracker(),
    );
    addTearDown(phone.dispose);
    phone
      ..onboarded = true
      ..trackingEnabled = true
      ..accessGranted = true
      ..backgroundTrackingRunning = true;
    await show(phone);
    expect(
      line(),
      "Study switch: tap Studying on the Grindset notification so study time doesn't count.",
    );
    expect(tester.takeException(), isNull);
  });

  // Source: "the user can open that app's sessions for today ... Mark as
  // study ... Studied ... Undo".
  testWidgets('Activity lists today\'s sessions of a rule app to mark as '
      'study or undo', (tester) async {
    final (controller, store) = await open();
    final me = controller.deviceId;
    DateTime t(int h, int m) => DateTime.utc(2026, 11, 10, h, m);
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        focusBlock: false,
        dailyMinutes: 30,
      ),
    );
    for (final (id, source, from, minutes) in [
      ('a', 'web:youtube.com', t(8, 0), 20),
      ('b', 'web:youtube.com', t(9, 0), 10),
      ('c', 'web:youtube.com', t(9, 30), 10),
      ('d', 'web:example.test', t(9, 0), 5),
    ]) {
      await store.putUsage(
        UsageInterval(
          id: id,
          deviceId: me,
          source: source,
          start: from,
          end: from.add(Duration(minutes: minutes)),
        ),
      );
    }
    await store.putStudyPeriods([
      StudyPeriod(
        id: 'studied',
        deviceId: me,
        source: 'web:youtube.com',
        start: t(9, 0),
        end: t(9, 10),
      ),
    ]);
    await controller.reloadUsage();
    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('screen'),
        child: GrindsetApp(controller: controller, themeMode: ThemeMode.light),
      ),
    );
    await navigate(tester, 1);
    expect(find.text('Sessions'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('study-sessions-web:example.test')),
      findsNothing,
    );
    await expectLater(
      find.byKey(const ValueKey('screen')),
      matchesGoldenFile('goldens/activity-sessions-button.png'),
    );
    await tester.tap(find.text('Sessions'));
    await tester.pumpAndSettle();
    Finder inSession(int i, String text) => find.descendant(
      of: find.byKey(ValueKey('study-session-$i')),
      matching: find.text(text),
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('YouTube today'),
      ),
      findsOneWidget,
    );
    expect(inSession(0, '8:00 AM – 8:20 AM'), findsOneWidget);
    expect(inSession(0, '20 min'), findsOneWidget);
    expect(inSession(0, 'Mark as study'), findsOneWidget);
    expect(inSession(0, 'Undo'), findsNothing);
    expect(inSession(1, 'Studied'), findsOneWidget);
    expect(inSession(1, 'Undo'), findsOneWidget);
    expect(inSession(1, 'Mark as study'), findsNothing);
    expect(inSession(2, 'Mark as study'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('screen')),
      matchesGoldenFile('goldens/activity-study-sessions.png'),
    );
    await tester.tap(inSession(0, 'Mark as study'));
    await tester.pumpAndSettle();
    expect(inSession(0, 'Studied'), findsOneWidget);
    expect(inSession(0, 'Undo'), findsOneWidget);
    final marked = (await store.studyPeriods()).firstWhere(
      (p) => p.id != 'studied',
    );
    expect((marked.deviceId, marked.start, marked.end), (me, t(8, 0), t(8, 20)));
    await tester.tap(inSession(1, 'Undo'));
    await tester.pumpAndSettle();
    expect(inSession(1, 'Mark as study'), findsOneWidget);
    expect(inSession(1, 'Undo'), findsNothing);
    expect((await store.studyPeriods()).map((p) => p.id), [marked.id]);
    expect(await store.removedStudyPeriods(), {'studied'});
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with breaks off, a finished focus offers more focus and the '
      'menu no break; a running break still shows', (tester) async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final (controller, store) = await open(clock: () => now);
    viewport(tester, const Size(390, 844));
    await controller.setBreaksBetweenSessions(false);
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    now = now.add(const Duration(minutes: 26));
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Focus done'), findsOneWidget);
    expect(find.text('25:00'), findsOneWidget);
    expect(find.text('Lock in'), findsOneWidget);
    expect(find.text('Start break'), findsNothing);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Switch to break'), findsNothing);
    expect(find.textContaining('Duration ·'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // A break started elsewhere shows and can be ended.
    await controller.startSession(
      const Duration(minutes: 5),
      SessionPhase.rest,
    );
    await tester.pumpAndSettle();
    expect(find.text('End break'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.tap(find.text('End break'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();
    expect(controller.session!.running(now), isFalse);
    // Breaks back on: the menu offers one again.
    await controller.setBreaksBetweenSessions(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Switch to break'), findsOneWidget);
    expect(await store.setting('session_breaks_enabled'), 'true');
  });

  testWidgets('Settings switches warnings before a block and breaks, on by '
      'default, on this device', (tester) async {
    final (controller, store) = await open();
    viewport(tester, const Size(1280, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 4);
    expect(controller.blockWarningsEnabled, isTrue);
    expect(controller.breaksBetweenSessions, isTrue);
    for (final (title, key) in [
      ('Before an app is blocked', 'block_warnings_enabled'),
      ('Breaks between sessions', 'session_breaks_enabled'),
    ]) {
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(await store.setting(key), 'false');
    }
    expect(controller.blockWarningsEnabled, isFalse);
    expect(controller.breaksBetweenSessions, isFalse);
    expect(
      find.text(
        "A notice 2 minutes before the app or site you're using gets blocked. On this device.",
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'After a focus session, offer a break. Turn it off to only focus.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the first Lock in asks once for what Android needs, then '
      'starts as usual', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked.add(call.method);
      return switch (call.method) {
        'initialize' => true,
        'areNotificationsEnabled' || 'canScheduleExactNotifications' => false,
        _ => null,
      };
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
      completionAlerts: CompletionAlerts(android: true),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    expect(asked, isNot(contains('requestNotificationsPermission')));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    viewport(tester, const Size(390, 844));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lock in'));
    await settle();
    expect(find.text('Get told when the timer ends?'), findsOneWidget);
    expect(
      find.text(
        'Android asks to allow notifications, and alarms so the notice comes on time.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Not now'));
    await settle();
    expect(asked, isNot(contains('requestNotificationsPermission')));
    expect(find.byType(BreathingScreen), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lock in'));
    await settle();
    expect(find.text('Get told when the timer ends?'), findsNothing);
    expect(find.byType(BreathingScreen), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.runAsync(
      () => store.saveSetting('timer_permission_asked', ''),
    );
    await tester.tap(find.text('Lock in'));
    await settle();
    await tester.tap(find.text('Continue'));
    await settle();
    expect(asked, contains('requestNotificationsPermission'));
    expect(find.byType(BreathingScreen), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Activity shows Steam\'s two processes as one Steam row', (
    tester,
  ) async {
    final store = LocalStore.memory();
    final controller = AppController(
      store: store,
      tracker: _SteamTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    controller.onboarded = true;
    Future<void> used(String source, int hour) => store.putUsage(
      UsageInterval(
        id: '$source$hour',
        deviceId: controller.deviceId,
        source: source,
        start: DateTime.utc(2026, 11, 10, hour),
        end: DateTime.utc(2026, 11, 10, hour, 10),
      ),
    );
    viewport(tester, const Size(1280, 900));
    await used('windows:steamwebhelper.exe', 7);
    await controller.reloadUsage();
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 1);
    expect(find.text('Steam'), findsOneWidget);
    expect(find.text('Steam Client WebHelper'), findsNothing);

    await used('windows:steam.exe', 8);
    await controller.reloadUsage();
    await tester.pumpAndSettle();
    expect(find.text('Steam'), findsOneWidget);
    expect(find.text('20 min'), findsWidgets);
    await tester.tap(find.text('Weekly insights'));
    await tester.pumpAndSettle();
    expect(find.text('Steam'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('limiting Google Meet from Activity leaves Docs open', (
    tester,
  ) async {
    final (controller, store) = await open();
    for (final (id, host) in [
      ('meet', 'meet.google.com'),
      ('scholar', 'scholar.google.com'),
    ]) {
      await store.putUsage(
        UsageInterval(
          id: id,
          deviceId: controller.deviceId,
          source: 'web:$host',
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 8, id == 'meet' ? 20 : 10),
        ),
      );
    }
    await controller.reloadUsage();
    viewport(tester, const Size(1280, 900));
    await tester.pumpWidget(GrindsetApp(controller: controller));
    await navigate(tester, 1);
    expect(find.text('scholar.google.com'), findsOneWidget);
    expect(find.text('Google Search'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byTooltip('Limit Google Meet'),
        matching: find.text('Limit'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save rule'));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();
    final sources = controller.rules.single.sources;
    expect(sources, contains('web:meet.google.com'));
    expect(
      sources.any((s) => matchesSource(s, 'web:docs.google.com')),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a Games rule saved before Steam\'s helper is not offered again', (
    tester,
  ) async {
    final games = categoryPresets.firstWhere((p) => p.name == 'Games');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RuleStarters(
              rules: [
                ActivityRule(
                  id: 'games',
                  name: 'My games',
                  sources: games.sources.difference({
                    'windows:steamwebhelper.exe',
                    'windows:xboxpcappce.exe',
                  }),
                ),
              ],
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Games'), findsNothing);
    expect(find.text('Social media'), findsOneWidget);
  });

  // Earned time runs out with nothing else blocking: no strict lock holds then,
  // only the earned one.
  for (final (what, button) in [
    ('disconnect the browser extension', 'Disconnect'),
    ('reset this device', 'Reset this device'),
  ]) {
    testWidgets('with no earned time left, Settings does not $what at once', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: _WindowsTracker(),
        clock: () => now,
      );
      await controller.initialize(poll: false);
      controller.onboarded = true;
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await store.saveSetting('browser_pair_token', 'paired-token');
      controller.browserBridge = BrowserBridge(
        store: store,
        now: () => now,
        trackingEnabled: () => controller.trackingEnabled,
        restrictions: controller.websiteRestrictions,
      );
      await controller.saveRule(
        ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
      );
      await controller.setStrictMode(true);
      expect(controller.strictLock, isNull);
      expect(controller.outOfEarnedTime, isTrue);
      var resets = 0;
      viewport(tester, const Size(1120, 900));
      await tester.pumpWidget(
        GrindsetApp(controller: controller, resetDevice: () async => resets++),
      );
      await tester.pumpAndSettle();
      await navigate(tester, 4);
      Future<void> press() async {
        await tester.ensureVisible(find.text(button));
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
      }

      await press();
      expect(
        find.text(
          "Strict mode: you can't $what while no earned time is left.",
        ),
        findsOneWidget,
      );
      expect(find.text('Reset and close'), findsNothing);
      expect(await store.setting('browser_pair_token'), 'paired-token');

      controller.strictMode = false;
      await controller.setUnlockPause(30);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(button));
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Why do you need this?'), findsOneWidget);
      await tester.tap(find.text('Never mind'));
      await tester.pumpAndSettle();
      expect(find.text('Reset and close'), findsNothing);
      expect(await store.setting('browser_pair_token'), 'paired-token');
      expect(resets, 0);
    });
  }
}
