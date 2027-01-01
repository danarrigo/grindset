import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/app.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_profile.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/focus_profiles_panel.dart';
import 'package:grindset/ui/tracking_health_panel.dart';
import 'package:grindset/ui/weekly_insights_panel.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Windows extends NativeTracker {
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
  bool get isAndroid => false;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  void bindWindowsForeground(void Function()? onChanged) {}
  @override
  ForegroundApp? foreground() => null;
}

class _Android extends NativeTracker {
  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
}

void main() {
  setUpAll(tzdata.initializeTimeZones);
  late LocalStore store;
  late AppController c;
  late DateTime now;
  setUp(() async {
    now = DateTime.utc(2026, 11, 16, 12);
    store = LocalStore.memory();
    c = AppController(store: store, tracker: _Windows(), clock: () => now);
    await c.initialize(poll: false);
    c.onboarded = true;
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });
  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Focus shows a near limit whether or not budget notifications are on',
    (tester) async {
      await c.saveRule(
        ActivityRule(
          id: 'budget',
          name: 'Social',
          sources: ['windows:discord.exe'],
          dailyMinutes: 50,
        ),
      );
      await store.putUsage(
        UsageInterval(
          id: 'near-budget',
          deviceId: c.deviceId,
          source: 'windows:discord.exe',
          start: now.subtract(const Duration(minutes: 40)),
          end: now,
        ),
      );
      await c.reloadUsage();
      c.trackingEnabled = true;
      await tester.pumpWidget(GrindsetApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('Social: 10 min left today'), findsOneWidget);
      expect(c.budgetWarnings, isEmpty);
      await c.setBudgetWarningsEnabled(true);
      await tester.pumpAndSettle();
      expect(find.text('Social: 10 min left today'), findsOneWidget);
      expect(c.budgetWarnings.single.name, 'Social');
      expect(c.rules.single.dailyMinutes, 50);
      expect(await c.store.setting('completion_alerts_enabled'), isNull);
    },
  );

  testWidgets('a finished checklist folds to one line until opened', (
    tester,
  ) async {
    final phone = AppController(
      store: store,
      tracker: _Android(),
      clock: () => now,
    );
    addTearDown(phone.dispose);
    phone
      ..trackingEnabled = true
      ..accessGranted = true
      ..backgroundTrackingRunning = true
      ..androidBlockingEnabled = true;
    await phone.saveRule(
      ActivityRule(
        id: 'social',
        name: 'Social',
        sources: ['android:com.discord'],
        dailyMinutes: 30,
      ),
    );
    await show(tester, TrackingHealthPanel(controller: phone));
    expect(find.text('All set'), findsOneWidget);
    expect(find.text('App blocking'), findsNothing);
    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(find.text('App blocking'), findsOneWidget);
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.text('App blocking'), findsNothing);
    // Something breaking opens it again.
    phone.backgroundTrackingRunning = false;
    await show(tester, TrackingHealthPanel(controller: phone));
    expect(find.text('Show all'), findsNothing);
    expect(find.text('App blocking'), findsOneWidget);
  });

  testWidgets('the desktop sidebar marks Settings when setup is broken', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    c
      ..trackingEnabled = true
      ..accessGranted = true;
    await tester.pumpWidget(GrindsetApp(controller: c));
    await tester.pumpAndSettle();
    // Without a browser bridge, the extension step is broken.
    expect(find.byKey(const ValueKey('nav-attention')), findsOneWidget);
    expect(
      find.byTooltip('Settings, needs attention (Ctrl+5)'),
      findsOneWidget,
    );
  });

  testWidgets(
    'setup checklist shows off, ready and broken steps in plain words',
    (tester) async {
      await show(
        tester,
        TrackingHealthPanel(controller: c, onTracking: () {}, onRules: () {}),
      );
      expect(
        find.text('Off. Rules only work while this is on.'),
        findsOneWidget,
      );
      expect(find.text('Turn on'), findsOneWidget);
      expect(find.text('Unavailable. Restart Grindset.'), findsOneWidget);
      expect(find.text('Starts when tracking is on.'), findsOneWidget);
      expect(find.text('Setup · 0 of 4 done'), findsOneWidget);
      c.trackingEnabled = true;
      c.accessGranted = true;
      c.windowsForegroundEventsActive = true;
      await show(
        tester,
        TrackingHealthPanel(controller: c, onTracking: () {}, onRules: () {}),
      );
      expect(find.text('Turn on'), findsNothing);
      expect(find.text('Ready'), findsOneWidget);
      expect(find.text('Setup · 2 of 4 done'), findsOneWidget);
      c.windowsForegroundEventsActive = false;
      await show(
        tester,
        TrackingHealthPanel(controller: c, onTracking: () {}, onRules: () {}),
      );
      expect(find.text('Not working. Restart Grindset.'), findsOneWidget);
    },
  );
  testWidgets('Starts with Windows shows when startup was turned off', (
    tester,
  ) async {
    var turnedOn = 0;
    Future<void> panel() => show(
      tester,
      TrackingHealthPanel(controller: c, onStartup: () => turnedOn++),
    );
    await panel();
    expect(find.text('Starts with Windows'), findsNothing);
    c.trackingEnabled = true;
    c.windowsStartup = false;
    await panel();
    expect(
      find.text(
        'Off. After a restart, nothing is blocked until you open Grindset.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Turn on'));
    expect(turnedOn, 1);
    c.windowsStartup = true;
    await panel();
    expect(
      find.text('On. Grindset opens in the tray when you sign in.'),
      findsOneWidget,
    );
  });
  testWidgets(
    'Work creation is inert until the user explicitly confirms Use profile',
    (tester) async {
      await c.saveRule(
        ActivityRule(
          id: 'social',
          name: 'Social',
          sources: ['windows:discord.exe'],
          focusBlock: false,
          dailyMinutes: 47,
        ),
      );
      await show(tester, FocusProfilesPanel(controller: c));
      await tester.tap(find.text('Create Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Social'));
      await tester.tap(find.text('Save profile'));
      await tester.pumpAndSettle();
      expect(c.focusProfiles.single.name, 'Work');
      expect(c.rules.single.focusBlock, isFalse);
      await tester.tap(find.text('Use Work'));
      await tester.pumpAndSettle();
      expect(c.rules.single.focusBlock, isFalse);
      await tester.tap(find.text('Use profile'));
      await tester.pumpAndSettle();
      expect(c.rules.single.focusBlock, isTrue);
      expect(c.rules.single.dailyMinutes, 47);
      expect(c.session, isNull);
    },
  );
  testWidgets(
    'new panels remain usable on a narrow screen with enlarged text',
    (tester) async {
      await store.putUsage(
        UsageInterval(
          id: 'narrow',
          deviceId: c.deviceId,
          source: 'windows:long-application-name.exe',
          start: now.subtract(const Duration(minutes: 119)),
          end: now,
        ),
      );
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      for (final panel in <Widget>[
        TrackingHealthPanel(controller: c),
        FocusProfilesPanel(controller: c),
        WeeklyInsightsPanel(controller: c),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(padding: const EdgeInsets.all(16), child: panel),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'weekly no-data view marks days unknown instead of claiming zero distraction',
    (tester) async {
      await show(tester, WeeklyInsightsPanel(controller: c));
      expect(find.text('—'), findsWidgets);
      expect(find.text('No data yet'), findsWidgets);
      expect(find.text('Not recorded'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'weekly view uses confirmed records and labels current-budget projection',
    (tester) async {
      await c.saveRule(
        ActivityRule(
          id: 'social',
          name: 'Social',
          sources: ['windows:discord.exe'],
          dailyMinutes: 20,
        ),
      );
      await store.putUsage(
        UsageInterval(
          id: 'record',
          deviceId: c.deviceId,
          source: 'windows:discord.exe',
          start: now.subtract(const Duration(minutes: 30)),
          end: now,
        ),
      );
      await show(tester, WeeklyInsightsPanel(controller: c));
      expect(find.text('30 min'), findsWidgets);
      expect(find.text('Limits reached'), findsOneWidget);
      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.text('Social · 10 min over limit'), findsOneWidget);
      expect(find.text('Discord'), findsOneWidget);
      expect(find.text('windows:discord.exe'), findsNothing);
      await tester.tap(find.byTooltip('About weekly insights'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('apply your current daily limits'),
        findsOneWidget,
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('weekly view names the devices it shows', (tester) async {
    await c.saveRule(
      ActivityRule(
        id: 'social',
        name: 'Social',
        sources: ['windows:discord.exe'],
        dailyMinutes: 20,
      ),
    );
    await store.putUsage(
      UsageInterval(
        id: 'record',
        deviceId: 'phone',
        source: 'windows:discord.exe',
        start: now.subtract(const Duration(minutes: 30)),
        end: now,
      ),
    );
    await show(
      tester,
      WeeklyInsightsPanel(
        controller: c,
        allDevices: true,
        deviceName: 'all devices',
      ),
    );
    expect(find.text('All devices · Last 7 days'), findsOneWidget);
    expect(find.text('Social · 10 min over limit'), findsOneWidget);
    await tester.tap(find.byTooltip('About weekly insights'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        RegExp('this.device|other devices', caseSensitive: false),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());

    await show(
      tester,
      WeeklyInsightsPanel(
        controller: c,
        deviceId: 'phone',
        deviceName: 'Pixel',
      ),
    );
    expect(find.text('Pixel · Last 7 days'), findsOneWidget);
    await tester.tap(find.byTooltip('About weekly insights'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pixel alone'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rule a focus profile leaves out says what still opens it', (
    tester,
  ) async {
    await c.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: ['web:game.test']),
    );
    await c.saveRule(
      ActivityRule(id: 'video', name: 'Video', sources: ['web:youtube.com']),
    );
    await c.saveFocusProfile(
      FocusProfile(id: 'work', name: 'Work', ruleIds: ['video']),
    );
    await c.applyFocusProfile('work');
    await tester.pumpWidget(GrindsetApp(controller: c));
    await tester.tap(find.byKey(const ValueKey('nav-2')));
    await tester.pumpAndSettle();
    expect(find.text('Opens only on earned time'), findsOneWidget);
    expect(find.text('Tracked only, never blocked'), findsNothing);

    await c.setEarnedTime(enabled: false, focusMinutes: 5);
    await tester.pumpAndSettle();
    expect(find.text('Tracked only, never blocked'), findsOneWidget);
  });

  testWidgets(
    'applying a focus profile during blocking opens the unlock pause dialog',
    (tester) async {
      await c.saveRule(
        ActivityRule(
          id: 'social',
          name: 'Social',
          sources: ['windows:discord.exe'],
          focusBlock: false,
        ),
      );
      await c.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          focusBlock: true,
        ),
      );
      await c.saveFocusProfile(
        FocusProfile(id: 'work', name: 'Work', ruleIds: ['social']),
      );
      await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
      await c.setUnlockPause(30);

      await show(tester, FocusProfilesPanel(controller: c));
      await tester.tap(find.text('Use Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use profile'));
      await tester.pump();
      expect(find.text('Why do you need this?'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('unlock-reason')),
        'Switching task',
      );
      await tester.pump(const Duration(seconds: 30));
      await tester.tap(find.byKey(const ValueKey('unlock-continue')));
      await tester.pumpAndSettle();
      expect(c.selectedFocusProfile?.id, 'work');
      expect(find.textContaining('Give a reason'), findsNothing);
    },
  );

  testWidgets('weekly view shows the account focus, total and by day', (
    tester,
  ) async {
    c.history = [
      FocusSession(
        id: 'today',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 16, 8),
        end: DateTime.utc(2026, 11, 16, 10, 5),
      ),
      FocusSession(
        id: 'break',
        phase: SessionPhase.rest,
        start: DateTime.utc(2026, 11, 16, 10, 5),
        end: DateTime.utc(2026, 11, 16, 10, 20),
      ),
      FocusSession(
        id: 'monday',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 13, 9),
        end: DateTime.utc(2026, 11, 13, 9, 25),
      ),
    ];
    await show(
      tester,
      WeeklyInsightsPanel(
        controller: c,
        otherDevices: true,
        deviceName: 'this device',
      ),
    );
    expect(find.text('Focused on all devices'), findsOneWidget);
    expect(find.text('2 hr 30 min'), findsOneWidget);
    expect(find.text('2 hr 5 min focused'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('weekly-day-3')));
    await tester.pumpAndSettle();
    expect(find.text('25 min focused'), findsOneWidget);
    await show(
      tester,
      WeeklyInsightsPanel(
        controller: c,
        allDevices: true,
        otherDevices: true,
        deviceName: 'all devices',
      ),
    );
    expect(find.text('Focused'), findsOneWidget);
    expect(find.text('Focused on all devices'), findsNothing);
    expect(find.text('2 hr 30 min'), findsOneWidget);
    // Without other devices, the figure is simply this device's.
    await show(
      tester,
      WeeklyInsightsPanel(controller: c, deviceName: 'this device'),
    );
    expect(find.text('Focused'), findsOneWidget);
    expect(find.text('Focused on all devices'), findsNothing);
  });
  group('weekly insights on a stored file', () {
    late Directory directory;
    late LocalStore file;
    late AppController slow;
    late ScrollController scroll;
    final spinner = find.byType(CircularProgressIndicator);
    final report = find.text('Daily activity');

    Future<void> load(WidgetTester tester) => tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );

    Future<void> breakStore() =>
        file.customStatement('ALTER TABLE intervals RENAME TO unreadable');
    Future<void> repairStore() =>
        file.customStatement('ALTER TABLE unreadable RENAME TO intervals');

    Future<void> showPanel(WidgetTester tester, {bool fails = false}) async {
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('grindset-insights-');
        file = LocalStore.file(File('${directory.path}/test.sqlite'));
        slow = AppController(
          store: file,
          tracker: _Windows(),
          clock: () => now,
        );
        await slow.initialize(poll: false);
        if (fails) await breakStore();
      });
      addTearDown(() async {
        slow.dispose();
        await file.close();
        await directory.delete(recursive: true);
      });
      tester.view.physicalSize = const Size(600, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: WeeklyInsightsPanel(controller: slow),
            ),
          ),
        ),
      );
      expect(spinner, findsOneWidget);
      await load(tester);
      await tester.pump();
    }

    testWidgets('keeps the report and the place while it reloads', (
      tester,
    ) async {
      await showPanel(tester);
      expect(spinner, findsNothing);
      expect(report, findsOneWidget);
      scroll.jumpTo(150);
      await tester.pump();

      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(spinner, findsNothing);
      expect(report, findsOneWidget);
      expect(scroll.offset, 150);
      await load(tester);
      await tester.pump();
      expect(scroll.offset, 150);

      scroll.jumpTo(0);
      await tester.pump();
      await tester.tap(find.byTooltip('About weekly insights'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Updated 12:01 PM'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Refresh weekly insights'));
      await tester.pump();
      expect(spinner, findsNothing);
      expect(report, findsOneWidget);
      await load(tester);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keeps the report under the error when a reload fails', (
      tester,
    ) async {
      await showPanel(tester);
      final error = find.textContaining('Could not load recorded insights');
      await tester.runAsync(breakStore);
      await tester.tap(find.byTooltip('Refresh weekly insights'));
      await load(tester);
      await tester.pump();
      expect(error, findsOneWidget);
      expect(report, findsOneWidget);
      expect(spinner, findsNothing);
      expect(
        tester.getTopLeft(error).dy,
        lessThan(tester.getTopLeft(report).dy),
      );

      await tester.runAsync(repairStore);
      await tester.tap(find.byTooltip('Refresh weekly insights'));
      await load(tester);
      await tester.pump();
      expect(error, findsNothing);
      expect(report, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('shows only the error when nothing ever loaded', (
      tester,
    ) async {
      await showPanel(tester, fails: true);
      final error = find.textContaining('Could not load recorded insights');
      expect(
        find.text(
          'Could not load recorded insights. Grindset tries again every minute.',
        ),
        findsOneWidget,
      );
      expect(report, findsNothing);
      expect(spinner, findsNothing);
      await tester.runAsync(repairStore);
      await tester.tap(find.byTooltip('Refresh weekly insights'));
      await tester.pump();
      expect(spinner, findsOneWidget);
      expect(error, findsNothing);
      await load(tester);
      await tester.pump();
      expect(report, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
