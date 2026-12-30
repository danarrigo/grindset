import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/platform/windows_apps.dart';
import 'package:grindset/ui/rule_editor.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    RuleEditor editor,
    void Function(ActivityRule?) result,
  ) async {
    tester.view.physicalSize = const Size(1120, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result(
                await showDialog<ActivityRule>(
                  context: context,
                  builder: (_) => editor,
                ),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  ActivityRule existing() => ActivityRule(
    id: 'existing',
    name: 'Distractions',
    sources: ['windows:discord.exe'],
    focusBlock: false,
    dailyMinutes: 47,
    schedules: [
      ScheduleWindow(
        weekdays: [1, 2, 3, 4, 5],
        startMinute: 540,
        endMinute: 720,
      ),
      ScheduleWindow(weekdays: [5], startMinute: 1320, endMinute: 120),
    ],
  );

  testWidgets(
    'editing preserves every existing schedule, budget and identity',
    (tester) async {
      final rule = existing();
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: rule, timezone: 'Europe/London'),
        (value) => saved = value,
      );
      await tap(tester, 'Save rule');
      expect(saved!.toJson(), rule.toJson());
    },
  );
  testWidgets('set times start as weekdays 9 to 5 and can have more windows', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(
      tester,
      RuleEditor(sources: {'windows:discord.exe'}, timezone: 'Asia/Jakarta'),
      (value) => saved = value,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'discord',
    );
    await tester.pumpAndSettle();
    // Picking an app by name picks all of it: its apps and its website.
    await tester.tap(find.widgetWithText(ListTile, 'Discord'));
    await tester.pumpAndSettle();
    await tap(tester, 'At set times');
    expect(find.textContaining('Asia/Jakarta'), findsOneWidget);
    await tap(tester, 'Add more times');
    await tap(tester, 'Save rule');
    expect(saved!.name, 'Discord');
    expect(
      saved!.sources,
      containsAll(['windows:discord.exe', 'web:discord.com']),
    );
    expect(saved!.schedules, hasLength(2));
    expect(saved!.schedules.first.weekdays, {1, 2, 3, 4, 5});
    expect(saved!.schedules.first.startMinute, 540);
    expect(saved!.schedules.first.endMinute, 1020);
  });
  testWidgets(
    'a schedule can be removed without dropping another overnight window',
    (tester) async {
      final rule = existing();
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: rule),
        (value) => saved = value,
      );
      await tester.ensureVisible(find.byTooltip('Remove these times').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove these times').first);
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      expect(saved!.schedules.single.toJson(), rule.schedules.last.toJson());
      expect(saved!.dailyMinutes, 47);
      expect(saved!.focusBlock, isFalse);
    },
  );
  testWidgets(
    'empty weekdays are rejected without changing the original rule',
    (tester) async {
      final rule = ActivityRule(
        id: 'one',
        name: 'One',
        sources: ['windows:discord.exe'],
        schedules: [
          ScheduleWindow(weekdays: [1], startMinute: 540, endMinute: 1020),
        ],
      );
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: rule),
        (value) => saved = value,
      );
      await tap(tester, 'M');
      await tap(tester, 'Save rule');
      expect(saved, isNull);
      expect(find.textContaining('Choose weekdays'), findsOneWidget);
      expect(rule.schedules.single.weekdays, {1});
    },
  );

  testWidgets(
    'PC discovery is explicit, searchable, and accepts executable names with spaces',
    (tester) async {
      var loads = 0;
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(
          sources: {},
          loadWindowsApps: () async {
            loads++;
            return [
              const WindowsApp(
                source: 'windows:test app.exe',
                name: 'Test App',
                running: true,
              ),
            ];
          },
        ),
        (value) => saved = value,
      );
      expect(loads, 0);
      await tap(tester, 'Show apps on this PC');
      expect(loads, 1);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search apps and websites'),
        'Test App',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Test App'));
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      expect(saved!.name, 'Test App');
      expect(saved!.sources, {'windows:test app.exe'});
    },
  );
  testWidgets(
    'browse cancellation and scan errors do not erase existing selections',
    (tester) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(
          sources: {},
          rule: existing(),
          loadWindowsApps: () async => throw StateError('Scan unavailable'),
          browseWindowsApp: () async => null,
        ),
        (value) => saved = value,
      );
      await tap(tester, 'Add another app or website');
      await tap(tester, 'Show apps on this PC');
      expect(find.textContaining('Scan unavailable'), findsOneWidget);
      await tap(tester, 'Browse');
      await tap(tester, 'Save rule');
      expect(saved!.toJson(), existing().toJson());
    },
  );
  testWidgets('browsing selects the app without retaining executable paths', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(
      tester,
      RuleEditor(
        sources: {},
        browseWindowsApp: () async => const WindowsApp(
          source: 'windows:code.exe',
          name: 'Visual Studio Code',
        ),
      ),
      (value) => saved = value,
    );
    await tap(tester, 'Browse');
    await tap(tester, 'Save rule');
    expect(saved!.sources, {'windows:code.exe'});
    expect(saved!.name, 'Visual Studio Code');
  });

  testWidgets('a typed name ending in .exe is a Windows app', (tester) async {
    ActivityRule? saved;
    await open(
      tester,
      RuleEditor(sources: {}),
      (value) => saved = value,
    );
    final search = find.widgetWithText(TextField, 'Search apps and websites');
    Future<void> type(String text) async {
      await tester.enterText(search, text);
      await tester.pumpAndSettle();
    }

    for (final (typed, name) in [
      ('mygame.exe', 'mygame.exe'),
      ('MyGame.EXE', 'mygame.exe'),
      ('My Game.exe', 'my game.exe'),
      (r'C:\Games\My Game.exe', 'my game.exe'),
      (r'"C:\Games\My Game.exe"', 'my game.exe'),
      (r'"D:\Games, old\Run, Now.exe"', 'run, now.exe'),
      ('c:/Games/My Game.exe', 'my game.exe'),
      (r'%LOCALAPPDATA%\Game\game.exe', 'game.exe'),
      (r'\\server\share\game.exe', 'game.exe'),
      ('"my game.exe"', 'my game.exe'),
      ('windows:game.exe', 'game.exe'),
    ]) {
      await type(typed);
      final row = find.widgetWithText(ListTile, 'Add $name');
      expect(row, findsOneWidget, reason: typed);
      expect(
        find.descendant(of: row, matching: find.text('Windows app')),
        findsOneWidget,
        reason: typed,
      );
    }
    for (final (typed, name) in [
      ('https://example.com/setup.exe', 'example.com'),
      ('example.com/setup.exe', 'example.com'),
      ('example.com/files/My%20Setup.EXE', 'example.com'),
      ('example.com?file=setup.exe', 'example.com'),
      ('example.com', 'example.com'),
    ]) {
      await type(typed);
      final row = find.widgetWithText(ListTile, 'Add $name');
      expect(
        find.descendant(of: row, matching: find.text('Website')),
        findsOneWidget,
        reason: typed,
      );
    }
    await type('two words');
    expect(find.textContaining('Add '), findsNothing);

    await type(r'"C:\Games\My Game.exe"');
    await tester.tap(find.widgetWithText(ListTile, 'Add my game.exe'));
    await tester.pumpAndSettle();
    await type('example.com/setup.exe');
    await tester.tap(find.widgetWithText(ListTile, 'Add example.com'));
    await tester.pumpAndSettle();
    await tap(tester, 'Save rule');
    expect(saved!.sources, {'windows:my game.exe', 'web:example.com'});
    expect(saved!.sources.every(syncableSource), isTrue);
  });

  testWidgets('pasted links and lists of addresses are read as websites', (
    tester,
  ) async {
    const google = {'web:google.com'};
    const two = {'web:youtube.com', 'web:reddit.com'};
    const munich = {'web:xn--mnchen-3ya.de'};
    for (final (typed, sources) in [
      ('https://www.google.com/maps/@-6.2,106.8,15z', google),
      ('google.com/maps/@-6.2,106.8,15z', google),
      ('https://google.com/maps/place/@-6.2,106.8,17z/data=!3m1,a.b', google),
      ('https://someone@google.com:443/a', google),
      ('youtube.com,reddit.com', two),
      ('youtube.com, reddit.com', two),
      ('youtube.com/,reddit.com', two),
      ('youtube.com/feed, reddit.com/r/all,', two),
      ('https://youtube.com/a,https://reddit.com/b', two),
      ('youtube.com/a,web:reddit.com', two),
      ('münchen.de', munich),
      ('https://www.München.de/rathaus?a=b', munich),
      ('192.168.1.20:8080/admin', {'web:192.168.1.20'}),
    ]) {
      ActivityRule? saved;
      await open(tester, RuleEditor(sources: {}), (value) => saved = value);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search apps and websites'),
        typed,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Add '), findsOneWidget, reason: typed);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      expect(saved?.sources, sources, reason: typed);
    }
  });

  testWidgets('text that only looks like an address is searched for', (
    tester,
  ) async {
    await open(tester, RuleEditor(sources: {}), (_) {});
    for (final typed in [
      'gpt-3.5',
      '106.8,15z',
      'how to cook. rice',
      'foo, example.com',
      'note:this',
      'ftp://example.com',
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, 'Search apps and websites'),
        typed,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Add '), findsNothing, reason: typed);
    }
  });

  testWidgets('tapping an address the rule already has keeps it', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(
      tester,
      RuleEditor(
        sources: {},
        rule: ActivityRule(
          id: 'v',
          name: 'Video',
          sources: ['web:example.com', 'web:other.test'],
        ),
      ),
      (value) => saved = value,
    );
    await tap(tester, 'Add another app or website');
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'example.com',
    );
    await tester.pumpAndSettle();
    expect(find.text('Add example.com'), findsNothing);
    await tap(tester, 'Already in this rule');
    await tap(tester, 'Save rule');
    expect(saved!.sources, {'web:example.com', 'web:other.test'});
  });

  testWidgets('"On this device" lists what was used here; the rest is found by '
      'searching', (tester) async {
    await open(
      tester,
      RuleEditor(
        sources: {'windows:here.exe'},
        known: {'windows:here.exe', 'windows:elsewhere.exe'},
        rule: ActivityRule(
          id: 'v',
          name: 'Video',
          sources: ['android:com.example.game'],
        ),
      ),
      (_) {},
    );
    await tap(tester, 'Add another app or website');
    Finder row(String name) => find.widgetWithText(ListTile, name);
    expect(find.text('On this device'), findsOneWidget);
    expect(row('here'), findsOneWidget);
    expect(row('elsewhere'), findsNothing);
    expect(row('Game'), findsNothing);
    for (final (typed, name) in [
      ('elsewh', 'elsewhere'),
      ('com.example', 'Game'),
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, 'Search apps and websites'),
        typed,
      );
      await tester.pumpAndSettle();
      expect(row(name), findsOneWidget);
    }
  });

  testWidgets('Windows itself is not offered, as it is never blocked', (
    tester,
  ) async {
    await open(
      tester,
      RuleEditor(
        sources: {'windows:explorer.exe', 'windows:game.exe'},
        recentUse: const [
          (source: 'windows:SystemSettings.exe', duration: Duration(hours: 2)),
        ],
      ),
      (_) {},
    );
    expect(find.widgetWithText(ListTile, 'game'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'explorer'), findsNothing);
    expect(find.text('You use these most'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'taskmgr.exe',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Add '), findsNothing);
    expect(find.textContaining('are never blocked'), findsOneWidget);
  });

  testWidgets('a screen reader hears what each checkbox in the list is for', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, RuleEditor(sources: {'windows:game.exe'}), (_) {});
    final boxes = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Checkbox),
    );
    expect(boxes, findsWidgets);
    for (var i = 0; i < boxes.evaluate().length; i++) {
      final row = find.ancestor(
        of: boxes.at(i),
        matching: find.byType(ListTile),
      );
      final title = tester.widget<ListTile>(row.first).title! as Text;
      expect(tester.getSemantics(boxes.at(i)).label, title.data);
    }
    semantics.dispose();
  });

  testWidgets('a whole company is one search away, and parts can be unticked', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(tester, RuleEditor(sources: {}), (value) => saved = value);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'google',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'All of Google');
    expect(find.text('All 12 Google services'), findsOneWidget);
    await tester.tap(find.byTooltip('Pick Google services one by one'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ListTile, 'Gmail'));
    await tester.tap(find.widgetWithText(ListTile, 'Gmail'));
    await tester.pumpAndSettle();
    // A partly chosen company lists each app it still covers.
    expect(find.text('All 12 Google services'), findsNothing);
    await tap(tester, 'Save rule');
    expect(saved!.name, 'Google');
    expect(
      saved!.sources,
      containsAll([
        'web:google.com',
        'web:youtube.com',
        'android:com.google.android.youtube',
      ]),
    );
    expect(saved!.sources, isNot(contains('android:com.google.android.gm')));
    expect(saved!.sources, isNot(contains('web:gmail.com')));
  });

  testWidgets(
    'most-used apps come first and phone apps are picked by name, never by ID',
    (tester) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(
          sources: {},
          recentUse: const [
            (source: 'web:youtube.com', duration: Duration(hours: 2)),
            (source: 'windows:chrome.exe', duration: Duration(hours: 5)),
            (
              source: 'android:com.example.game',
              duration: Duration(minutes: 40),
            ),
            (
              source: 'android:com.google.android.youtube',
              duration: Duration(minutes: 30),
            ),
          ],
          loadInstalledApps: () async => {
            'android:com.example.game': 'Pocket Knights',
            'android:com.example.notes': 'Field Notes',
          },
        ),
        (value) => saved = value,
      );
      expect(find.text('You use these most'), findsOneWidget);
      // YouTube's app and site add up; the whole browser is never suggested.
      expect(find.text('2 hr 30 min this week'), findsOneWidget);
      expect(find.text('Chrome'), findsNothing);
      expect(find.text('40 min this week'), findsOneWidget);
      // An installed app with no catalog entry shows by its own name.
      await tester.enterText(
        find.widgetWithText(TextField, 'Search apps and websites'),
        'field',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Field Notes'));
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      // Named after the app picked; nothing had to be typed.
      expect(saved!.name, 'Field Notes');
      expect(saved!.sources, ['android:com.example.notes']);
    },
  );

  testWidgets('the rule is named after what was picked until a name is typed', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(tester, RuleEditor(sources: {}), (value) => saved = value);
    expect(find.widgetWithText(TextFormField, 'Rule name'), findsNothing);
    final search = find.widgetWithText(TextField, 'Search apps and websites');
    for (final app in ['YouTube', 'TikTok', 'Reddit']) {
      await tester.enterText(search, app.toLowerCase());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, app).first);
      await tester.pumpAndSettle();
    }
    final name = find.widgetWithText(TextFormField, 'Rule name');
    String current() => tester.widget<TextFormField>(name).controller!.text;
    expect(current(), 'YouTube, TikTok and 1 more');
    await tester.tap(find.byTooltip('Remove YouTube'));
    await tester.pumpAndSettle();
    expect(current(), 'TikTok and Reddit');
    await tester.enterText(name, 'Scrolling');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove Reddit'));
    await tester.pumpAndSettle();
    expect(current(), 'Scrolling');
    await tap(tester, 'Save rule');
    expect(saved!.name, 'Scrolling');
  });

  testWidgets('the summary mentions earned time only while it is on', (
    tester,
  ) async {
    await open(
      tester,
      RuleEditor(sources: const {}, rule: existing()),
      (_) {},
    );
    expect(
      find.textContaining('It opens only on time you earned by focusing'),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.byType(RuleEditor))).pop();
    await tester.pumpAndSettle();
    await open(
      tester,
      RuleEditor(sources: const {}, rule: existing(), earnedTime: false),
      (_) {},
    );
    expect(find.textContaining('earned'), findsNothing);
    expect(find.textContaining('Distractions is blocked'), findsOneWidget);
  });

  /// A rule whose focus choice here is not the one it was made with, as after
  /// a focus profile or on another device.
  ActivityRule games({required bool focus, required bool earned}) =>
      ActivityRule(
        id: 'games',
        name: 'Games',
        sources: ['web:game.test'],
        focusBlock: focus,
        earnedBlock: earned,
      );
  String summary(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('rule-summary')))
      .data!;

  testWidgets('renaming a rule does not change whether it needs earned time', (
    tester,
  ) async {
    for (final (rule, says) in [
      (games(focus: true, earned: false), 'Games is blocked while you focus.'),
      (
        games(focus: false, earned: true),
        'Games opens only on time you earned by focusing. '
            'You can turn this off in Settings.',
      ),
    ]) {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: const {}, rule: rule),
        (value) => saved = value,
      );
      expect(summary(tester), says);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Rule name'),
        'Play',
      );
      await tap(tester, 'Save rule');
      expect(saved!.name, 'Play');
      expect(saved!.focusBlock, rule.focusBlock);
      expect(saved!.gatesEarnedTime, rule.gatesEarnedTime);
    }
  });

  testWidgets('changing when a rule blocks decides if it needs earned time', (
    tester,
  ) async {
    ActivityRule? saved;
    await open(
      tester,
      RuleEditor(sources: const {}, rule: games(focus: true, earned: false)),
      (value) => saved = value,
    );
    await tap(tester, 'After a daily limit');
    expect(summary(tester), contains('only on time you earned'));
    await tap(tester, 'Save rule');
    expect(saved!.gatesEarnedTime, isTrue);

    await open(
      tester,
      RuleEditor(sources: const {}, rule: games(focus: false, earned: true)),
      (value) => saved = value,
    );
    await tap(tester, "While I'm focusing");
    await tap(tester, "While I'm focusing");
    expect(summary(tester), 'Games will only be tracked. Nothing is blocked.');
    await tap(tester, 'Save rule');
    expect(saved!.gatesEarnedTime, isFalse);
  });

  testWidgets(
    'pasted URLs normalize to hosts, invalid Android IDs are rejected, and unsyncable sources are hidden',
    (tester) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(
          sources: const {'windows:not_an_exe', 'android:not_a_package'},
          recentUse: const [
            (source: 'windows:weird_bin', duration: Duration(minutes: 20)),
          ],
        ),
        (value) => saved = value,
      );
      expect(find.text('not_an_exe'), findsNothing);
      expect(find.text('weird_bin'), findsNothing);

      final search = find.widgetWithText(TextField, 'Search apps and websites');
      await tester.enterText(search, 'android:youtube');
      await tester.pumpAndSettle();
      expect(find.text('Android app'), findsNothing);

      await tester.enterText(search, 'https://www.x.com/home?tab=1#top');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Add x.com').first);
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      expect(saved!.sources, {'web:x.com'});
    },
  );
  group('a different limit on weekends', () {
    ActivityRule limited({int? weekend}) => ActivityRule(
      id: 'video',
      name: 'Video',
      sources: ['web:youtube.com'],
      focusBlock: false,
      dailyMinutes: 30,
      weekendMinutes: weekend,
    );
    Finder chip(String label) => find.widgetWithText(ChoiceChip, label);
    // The weekend row comes second, so its chips are the last ones.
    Finder weekendChip(String label) => chip(label).last;
    String summary(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('rule-summary'))).data!;
    Future<void> tapFinder(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('starts unticked; ticked, it names the days and starts at '
        '2 hr', (tester) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: limited(), timezone: 'Asia/Jakarta'),
        (value) => saved = value,
      );
      expect(find.text('Different on weekends'), findsOneWidget);
      expect(find.text('Monday to Friday'), findsNothing);
      expect(find.text('Saturday and Sunday'), findsNothing);
      expect(chip('2 hr'), findsNothing);
      expect(summary(tester), contains('after 30 min a day.'));
      await tap(tester, 'Different on weekends');
      expect(find.text('Monday to Friday'), findsOneWidget);
      expect(find.text('Saturday and Sunday'), findsOneWidget);
      expect(chip('Custom'), findsNWidgets(2));
      expect(tester.widget<ChoiceChip>(chip('2 hr')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chip('30 min').first).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chip('30 min').last).selected, isFalse);
      expect(
        summary(tester),
        contains('after 30 min a day (2 hr on weekends).'),
      );
      // The weekday row keeps its choices; the weekend row has its own.
      expect(chip('15 min'), findsOneWidget);
      expect(chip('1 hr'), findsNWidgets(2));
      await tap(tester, 'Save rule');
      expect(saved!.dailyMinutes, 30);
      expect(saved!.weekendMinutes, 120);
      expect(saved!.toJson()['weekend_minutes'], 120);
    });

    testWidgets('a choice, then Custom, sets the weekend limit', (
      tester,
    ) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: limited(), timezone: 'Asia/Jakarta'),
        (value) => saved = value,
      );
      await tap(tester, 'Different on weekends');
      await tapFinder(tester, weekendChip('1 hr'));
      expect(tester.widget<ChoiceChip>(weekendChip('1 hr')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chip('1 hr').first).selected, isFalse);
      expect(summary(tester), contains('(1 hr on weekends)'));
      await tapFinder(tester, weekendChip('Custom'));
      final field = find.widgetWithText(
        TextFormField,
        'Minutes a day, Saturday and Sunday',
      );
      expect(field, findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Minutes a day'), findsNothing);
      await tester.enterText(field, '90');
      await tester.pumpAndSettle();
      expect(
        summary(tester),
        contains('after 30 min a day (1 hr 30 min on weekends)'),
      );
      // Changing the weekday limit leaves the weekend one alone.
      await tapFinder(tester, chip('15 min'));
      await tap(tester, 'Save rule');
      expect(saved!.dailyMinutes, 15);
      expect(saved!.weekendMinutes, 90);
    });

    testWidgets('both Custom fields are told apart', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(
        tester,
        RuleEditor(sources: {}, rule: limited(), timezone: 'Asia/Jakarta'),
        (_) {},
      );
      await tap(tester, 'Different on weekends');
      await tapFinder(tester, chip('Custom').first);
      await tapFinder(tester, weekendChip('Custom'));
      expect(
        find.widgetWithText(TextFormField, 'Minutes a day, Monday to Friday'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(
          TextFormField,
          'Minutes a day, Saturday and Sunday',
        ),
        findsOneWidget,
      );
      for (final label in [
        '15 min, Monday to Friday',
        '30 min, Monday to Friday',
        '1 hr, Monday to Friday',
        'Custom, Monday to Friday',
        '30 min, Saturday and Sunday',
        '1 hr, Saturday and Sunday',
        '2 hr, Saturday and Sunday',
        'Custom, Saturday and Sunday',
      ]) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      semantics.dispose();
    });

    testWidgets('the same limit on both days is saved as one daily limit', (
      tester,
    ) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(sources: {}, rule: limited(), timezone: 'Asia/Jakarta'),
        (value) => saved = value,
      );
      await tap(tester, 'Different on weekends');
      await tapFinder(tester, weekendChip('30 min'));
      expect(summary(tester), contains('after 30 min a day.'));
      expect(summary(tester), isNot(contains('weekends')));
      await tap(tester, 'Save rule');
      expect(saved!.dailyMinutes, 30);
      expect(saved!.weekendMinutes, isNull);
      expect(saved!.toJson(), isNot(contains('weekend_minutes')));
    });

    testWidgets('unticking removes it, and unticking the daily limit removes '
        'both', (tester) async {
      ActivityRule? saved;
      await open(
        tester,
        RuleEditor(
          sources: {},
          rule: limited(weekend: 120),
          timezone: 'Asia/Jakarta',
        ),
        (value) => saved = value,
      );
      await tap(tester, 'Different on weekends');
      expect(find.text('Saturday and Sunday'), findsNothing);
      await tap(tester, 'Save rule');
      expect(saved!.dailyMinutes, 30);
      expect(saved!.weekendMinutes, isNull);

      saved = null;
      await open(
        tester,
        RuleEditor(
          sources: {},
          rule: limited(weekend: 120),
          timezone: 'Asia/Jakarta',
        ),
        (value) => saved = value,
      );
      await tap(tester, 'After a daily limit');
      expect(find.text('Different on weekends'), findsNothing);
      await tap(tester, 'Save rule');
      expect(saved!.dailyMinutes, isNull);
      expect(saved!.weekendMinutes, isNull);
      expect(saved!.toJson(), isNot(contains('weekend_minutes')));
    });

    testWidgets('reopening shows the weekend limit, in Custom when it is not '
        'a choice', (tester) async {
      ActivityRule? saved;
      final chosen = limited(weekend: 60);
      await open(
        tester,
        RuleEditor(sources: {}, rule: chosen, timezone: 'Asia/Jakarta'),
        (value) => saved = value,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Different on weekends'),
            )
            .value,
        isTrue,
      );
      expect(tester.widget<ChoiceChip>(weekendChip('1 hr')).selected, isTrue);
      expect(
        summary(tester),
        contains('after 30 min a day (1 hr on weekends)'),
      );
      await tap(tester, 'Save rule');
      expect(saved!.toJson(), chosen.toJson());

      final custom = limited(weekend: 95);
      await open(
        tester,
        RuleEditor(sources: {}, rule: custom, timezone: 'Asia/Jakarta'),
        (value) => saved = value,
      );
      expect(tester.widget<ChoiceChip>(weekendChip('Custom')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chip('Custom').first).selected, isFalse);
      final field = find.widgetWithText(
        TextFormField,
        'Minutes a day, Saturday and Sunday',
      );
      expect(tester.widget<TextFormField>(field).controller!.text, '95');
      await tap(tester, 'Save rule');
      expect(saved!.toJson(), custom.toJson());
    });

    testWidgets('an invalid weekend limit stops the save', (tester) async {
      ActivityRule? saved;
      var closed = false;
      await open(
        tester,
        RuleEditor(sources: {}, rule: limited(), timezone: 'Asia/Jakarta'),
        (value) {
          saved = value;
          closed = true;
        },
      );
      await tap(tester, 'Different on weekends');
      await tapFinder(tester, weekendChip('Custom'));
      final field = find.widgetWithText(
        TextFormField,
        'Minutes a day, Saturday and Sunday',
      );
      for (final value in ['0', '1441', '']) {
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
        await tap(tester, 'Save rule');
        expect(closed, isFalse, reason: value);
        expect(find.text('Choose 1 to 1440 minutes'), findsOneWidget);
      }
      await tester.enterText(field, '1440');
      await tester.pumpAndSettle();
      await tap(tester, 'Save rule');
      expect(saved!.weekendMinutes, 1440);
    });

    for (final width in [320.0, 390.0]) {
      testWidgets('fits at ${width.toInt()} px with 200% text', (tester) async {
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<ActivityRule>(
                    context: context,
                    builder: (_) => RuleEditor(
                      sources: {},
                      rule: limited(weekend: 95),
                      timezone: 'Asia/Jakarta',
                    ),
                  ),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open editor'));
        await tester.pumpAndSettle();
        await tapFinder(tester, chip('Custom').first);
        for (final label in [
          'Monday to Friday',
          'Saturday and Sunday',
          'Different on weekends',
        ]) {
          await tester.ensureVisible(find.text(label));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  const note =
      'Google Search also blocks every other Google site, such as Docs, Gmail and Drive.';

  testWidgets('a rule with google.com says it blocks every Google site', (
    tester,
  ) async {
    await open(tester, RuleEditor(sources: {}), (_) {});
    expect(find.text(note), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps and websites'),
      'Google Search',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Google Search'));
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Remove Google Search'));
    await tester.tap(find.byTooltip('Remove Google Search'));
    await tester.pumpAndSettle();
    expect(find.text(note), findsNothing);
  });

  testWidgets('the Google note fits a phone with 200% text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RuleEditor(
            sources: {},
            rule: ActivityRule(
              id: 'g',
              name: 'Google Search',
              sources: ['web:google.com'],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(note));
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a company saved before a helper process stays one row', (
    tester,
  ) async {
    final family = catalogFamilies.firstWhere((f) => f.name == 'Microsoft');
    await open(
      tester,
      RuleEditor(
        sources: {},
        rule: ActivityRule(
          id: 'ms',
          name: 'Microsoft',
          sources: family.sources.difference({'windows:xboxpcappce.exe'}),
        ),
      ),
      (_) {},
    );
    expect(
      find.text('All ${family.members.length} Microsoft services'),
      findsOneWidget,
    );
  });
}
