// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/platform/desktop_lifecycle.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/legacy.dart';

class _Startup implements LaunchAtStartup {
  final calls = <String>[];

  @override
  void setup({
    required String appName,
    required String appPath,
    String? packageName,
    List<String> args = const [],
  }) => calls.add('setup');

  @override
  Future<bool> enable() async {
    calls.add('enable');
    return true;
  }

  @override
  Future<bool> disable() async {
    calls.add('disable');
    return true;
  }

  @override
  Future<bool> isEnabled() async => true;
}

/// The real tray calls the operating system's library directly, so no test can
/// reach it through a platform channel.
class _Tray implements TrayManager {
  final hovers = <String>[];
  final menus = <Menu>[];

  @override
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    TrayIconPosition iconPosition = TrayIconPosition.left,
    int iconSize = 18,
  }) async {}

  @override
  Future<void> setToolTip(String toolTip) async => hovers.add(toolTip);

  @override
  Future<void> setContextMenu(Menu menu) async => menus.add(menu);

  @override
  void addListener(TrayListener listener) {}

  int removed = 0;
  int destroyed = 0;

  @override
  void removeListener(TrayListener listener) => removed++;

  @override
  Future<void> destroy() async => destroyed++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  const screenChannel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const display = {
    'id': '0',
    'size': {'width': 1920.0, 'height': 1080.0},
    'visiblePosition': {'dx': 0.0, 'dy': 0.0},
    'visibleSize': {'width': 1920.0, 'height': 1040.0},
    'scaleFactor': 1,
  };

  for (final manageStartup in [true, false]) {
    test(
      '${manageStartup ? 'normal installation manages' : 'isolated preview preserves'} sign-in startup',
      () async {
        final startup = _Startup();
        final lifecycle = DesktopLifecycle(
          quit: () async {},
          manageStartup: manageStartup,
          startup: startup,
        );
        await lifecycle.enableStartup();
        await lifecycle.disableStartup();
        expect(startup.calls, manageStartup ? ['enable', 'disable'] : isEmpty);
      },
    );
  }

  for (final turnedOff in [true, false]) {
    test(
      'a launch ${turnedOff ? 'respects startup turned off in Task Manager' : 'puts back a lost startup entry'}',
      () async {
        final startup = _Startup();
        final asked = <String>[];
        await DesktopLifecycle(
          quit: () async {},
          startup: startup,
          turnedOff: (name) {
            asked.add(name);
            return turnedOff;
          },
        ).restoreStartup();
        expect(asked, ['Grindset']);
        expect(startup.calls, turnedOff ? isEmpty : ['enable']);
      },
    );
  }

  test('startup is on only for this installation\'s own entry, not turned off '
      'in Windows', () {
    final own = '${Platform.resolvedExecutable} --background';
    bool? enabled(String? command, {bool off = false, bool manage = true}) =>
        DesktopLifecycle(
          quit: () async {},
          manageStartup: manage,
          startup: _Startup(),
          command: (_) => command,
          turnedOff: (_) => off,
        ).startupEnabled();
    expect(enabled(own), isTrue);
    expect(enabled(own, off: true), isFalse);
    expect(enabled(null), isFalse);
    expect(enabled(r'C:\Old\grindset.exe --background'), isFalse);
    expect(enabled(own, manage: false), isNull);
  });

  test('an isolated preview never touches startup at launch', () async {
    final startup = _Startup();
    await DesktopLifecycle(
      quit: () async {},
      manageStartup: false,
      startup: startup,
      turnedOff: (_) => false,
    ).restoreStartup();
    expect(startup.calls, isEmpty);
  });

  const app = ForegroundApp('windows:discord.exe', 'Discord', processId: 42);

  test('quitting cleans up the tray even when the block cannot be dismissed', () async {
    messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
      call,
    ) async {
      if (call.method == 'presentRestriction') return 'shown';
      throw PlatformException(code: 'GONE');
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, null),
    );
    final tray = _Tray();
    final lifecycle = DesktopLifecycle(quit: () async {}, tray: tray);
    expect(await lifecycle.showRestriction(app), isTrue);
    await expectLater(lifecycle.dispose(), throwsA(isA<PlatformException>()));
    expect(tray.removed, 1);
    expect(tray.destroyed, 1);
  });
  for (final focused in [true, false]) {
    test(
      'restriction activation ${focused ? 'verifies foreground' : 'reports Windows refusal'}',
      () async {
        final calls = <String>[];
        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          calls.add(call.method);
          return call.method == 'isMinimized' ? false : null;
        });
        messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
          call,
        ) async {
          expect(call.method, 'presentRestriction');
          expect(call.arguments, {'pid': 42, 'source': 'windows:discord.exe'});
          calls.add(call.method);
          if (!focused) throw PlatformException(code: 'RESTRICTION_REFUSED');
          return 'shown';
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(windowChannel, null);
          messenger.setMockMethodCallHandler(
            NativeTracker.windowsChannel,
            null,
          );
        });
        final lifecycle = DesktopLifecycle(
          quit: () async {},
          manageStartup: false,
        );
        await expectLater(
          lifecycle.showRestriction(app),
          focused ? completion(isTrue) : throwsA(isA<PlatformException>()),
        );
        expect(calls, ['presentRestriction']);
      },
    );
  }

  test(
    'closing an active restriction cannot hide it like a normal tray window',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        calls.add(call.method);
        return call.method == 'isMinimized' ? false : null;
      });
      messenger.setMockMethodCallHandler(
        NativeTracker.windowsChannel,
        (_) async => 'shown',
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(windowChannel, null);
        messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, null);
      });
      final lifecycle = DesktopLifecycle(
        quit: () async {},
        manageStartup: false,
      );
      await lifecycle.showRestriction(app);
      calls.clear();
      lifecycle.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      expect(calls, isNot(contains('hide')));
    },
  );

  test(
    'dismissal racing a native presentation restores the window afterwards',
    () async {
      final started = Completer<void>();
      final finish = Completer<String>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'presentRestriction') {
          started.complete();
          return finish.future;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          NativeTracker.windowsChannel,
          null,
        ),
      );
      final lifecycle = DesktopLifecycle(
        quit: () async {},
        manageStartup: false,
      );
      final showing = lifecycle.showRestriction(app);
      await started.future;
      final dismissing = lifecycle.dismissRestriction();
      finish.complete('shown');
      expect(await showing, isFalse);
      await dismissing;
      expect(calls, ['presentRestriction', 'dismissRestriction']);
    },
  );

  test('a cover left up by a stale answer is still taken down', () async {
    final calls = <String>[];
    var answer = 'shown';
    messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
      call,
    ) async {
      calls.add(call.method);
      return call.method == 'presentRestriction' ? answer : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        NativeTracker.windowsChannel,
        null,
      ),
    );
    final lifecycle = DesktopLifecycle(quit: () async {}, manageStartup: false);
    expect(await lifecycle.showRestriction(app), isTrue);
    answer = 'stale';
    expect(
      await lifecycle.showRestriction(
        const ForegroundApp('windows:game.exe', 'Game', processId: 43),
      ),
      isFalse,
    );
    await lifecycle.dismissRestriction();
    await lifecycle.dismissRestriction();
    expect(calls, [
      'presentRestriction',
      'presentRestriction',
      'dismissRestriction',
    ]);
  });

  // Windows reports a maximized window that comes back from the taskbar as
  // maximized, never as restored.
  test('the page updates again when a minimized window comes back', () {
    final lifecycle = DesktopLifecycle(quit: () async {}, manageStartup: false);
    for (final back in ['restore', 'maximize', 'unmaximize']) {
      lifecycle.onWindowEvent('minimize');
      expect(lifecycle.visible.value, isFalse);
      lifecycle.onWindowEvent(back);
      expect(lifecycle.visible.value, isTrue, reason: back);
    }
  });

  test('resizing a window hidden in the tray does not make it visible', () {
    final lifecycle = DesktopLifecycle(quit: () async {}, manageStartup: false);
    lifecycle.onWindowEvent('hide');
    lifecycle.onWindowEvent('maximize');
    expect(lifecycle.visible.value, isFalse);
    lifecycle.onWindowEvent('show');
    expect(lifecycle.visible.value, isTrue);
  });

  for (final minimized in [true, false]) {
    test(
      'opening Grindset ${minimized ? 'restores a minimized window' : 'keeps a maximized window maximized'}',
      () async {
        final calls = <String>[];
        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          calls.add(call.method);
          return call.method == 'isMinimized' ? minimized : null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(windowChannel, null),
        );
        await DesktopLifecycle(quit: () async {}, manageStartup: false).show();
        expect(calls, containsAllInOrder(['show', 'focus']));
        expect(calls.contains('restore'), minimized);
      },
    );
  }

  // Source: "there should be like something showing how much earned minutes
  // already"; the captain chose the Windows tray icon's hover among its places.
  test(
    'the tray hover follows the balance and gets its own text back',
    () async {
      final tray = _Tray();
      final lifecycle = DesktopLifecycle(
        quit: () async {},
        manageStartup: false,
        tray: tray,
      );
      // No rule blocks anything: the hover set at startup stays.
      await lifecycle.setTrayHover(null);
      await lifecycle.setTrayHover('Grindset - 12 min of earned time left');
      await lifecycle.setTrayHover('Grindset - 12 min of earned time left');
      await lifecycle.setTrayHover(null);
      expect(tray.hovers, [
        'Grindset - 12 min of earned time left',
        'Grindset - foreground activity and focus',
      ]);
    },
  );

  // Source: the study switch "above Open Grindset" in the tray's menu, for
  // the last real app in front, as the controller offers it.
  test('the tray menu shows the study item above Open Grindset and a click '
      'asks for what it showed', () async {
    final tray = _Tray();
    final lifecycle = DesktopLifecycle(
      quit: () async {},
      manageStartup: false,
      tray: tray,
    );
    final clicks = <(bool, String)>[];
    lifecycle.onStudy = (start, source) => clicks.add((start, source));
    List<String?> labels() => [
      for (final item in tray.menus.last.items ?? <MenuItem>[]) item.label,
    ];
    const start = (
      start: true,
      source: 'windows:player.exe',
      label: 'Studying: Player',
    );
    await lifecycle.setStudyItem(start);
    await lifecycle.setStudyItem(start);
    expect(tray.menus, hasLength(1));
    expect(labels(), [
      'Studying: Player',
      'Open Grindset',
      null,
      'Quit (stops tracking)',
    ]);
    lifecycle.onTrayMenuItemClick(tray.menus.last.items!.first);
    expect(clicks, [(true, 'windows:player.exe')]);
    await lifecycle.setStudyItem((
      start: false,
      source: 'windows:player.exe',
      label: 'Done studying',
    ));
    expect(labels().first, 'Done studying');
    lifecycle.onTrayMenuItemClick(tray.menus.last.items!.first);
    expect(clicks.last, (false, 'windows:player.exe'));
    await lifecycle.setStudyItem(null);
    expect(labels(), ['Open Grindset', null, 'Quit (stops tracking)']);
  });

  // Source: the tray label shows the study shortcut when it is registered,
  // after a tab so Windows right-aligns it.
  test('the study item shows its shortcut only when it is given', () async {
    final tray = _Tray();
    final lifecycle = DesktopLifecycle(
      quit: () async {},
      manageStartup: false,
      tray: tray,
    );
    final clicks = <(bool, String)>[];
    lifecycle.onStudy = (start, source) => clicks.add((start, source));
    String? first() => tray.menus.last.items!.first.label;
    const start = (
      start: true,
      source: 'windows:player.exe',
      label: 'Studying: Player',
    );
    await lifecycle.setStudyItem(start, shortcut: 'Ctrl+Alt+Shift+S');
    expect(first(), 'Studying: Player\tCtrl+Alt+Shift+S');
    lifecycle.onTrayMenuItemClick(tray.menus.last.items!.first);
    expect(clicks, [(true, 'windows:player.exe')]);
    await lifecycle.setStudyItem(start);
    expect(first(), 'Studying: Player');
    await lifecycle.setStudyItem((
      start: false,
      source: 'windows:player.exe',
      label: 'Done studying',
    ), shortcut: 'Ctrl+Alt+Shift+S');
    expect(first(), 'Done studying\tCtrl+Alt+Shift+S');
    expect(tray.menus, hasLength(3));
  });

  for (final background in [true, false]) {
    test(
      '${background ? 'background' : 'normal'} startup awaits its OS visibility operation',
      () async {
        final visibilityStarted = Completer<void>();
        final visibilityFinished = Completer<void>();
        final calls = <String>[];
        final visibilityMethod = background ? 'hide' : 'show';
        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          calls.add(call.method);
          if (call.method == visibilityMethod) {
            visibilityStarted.complete();
            await visibilityFinished.future;
            return null;
          }
          return switch (call.method) {
            'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
            'getBounds' => {
              'x': 0.0,
              'y': 0.0,
              'width': 400.0,
              'height': 600.0,
            },
            _ => null,
          };
        });
        messenger.setMockMethodCallHandler(
          screenChannel,
          (call) async => switch (call.method) {
            'getPrimaryDisplay' => display,
            'getAllDisplays' => {
              'displays': [display],
            },
            'getCursorScreenPoint' => {'dx': 100.0, 'dy': 100.0},
            _ => null,
          },
        );
        final startup = _Startup();
        final lifecycle = DesktopLifecycle(
          quit: () async {},
          manageStartup: !background,
          startup: startup,
          tray: _Tray(),
        );
        var completed = false;
        final initialization = lifecycle
            .initialize(background: background)
            .then((_) {
              completed = true;
            });
        addTearDown(() async {
          if (!visibilityFinished.isCompleted) visibilityFinished.complete();
          await initialization;
          await lifecycle.dispose();
          for (final channel in [windowChannel, screenChannel]) {
            messenger.setMockMethodCallHandler(channel, null);
          }
        });

        await visibilityStarted.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);
        expect(
          completed,
          isFalse,
          reason: 'Startup must not finish while show/hide can still fail.',
        );
        visibilityFinished.complete();
        await initialization;
        expect(completed, isTrue);
        expect(startup.calls, background ? isEmpty : ['setup']);
        if (background) {
          expect(calls, isNot(contains('show')));
        } else {
          expect(calls, containsAllInOrder(['show', 'focus']));
        }
      },
    );
  }

  test(
    'showRestriction marks visible and dismissRestriction retries after a failed dismissal',
    () async {
      var failDismiss = true;
      var dismissCalls = 0;
      messenger.setMockMethodCallHandler(NativeTracker.windowsChannel, (
        call,
      ) async {
        if (call.method == 'presentRestriction') return 'shown';
        if (call.method == 'dismissRestriction') {
          dismissCalls++;
          if (failDismiss) throw PlatformException(code: 'DISMISS_FAILED');
          return null;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          NativeTracker.windowsChannel,
          null,
        ),
      );
      final lifecycle = DesktopLifecycle(
        quit: () async {},
        manageStartup: false,
      );
      lifecycle.visible.value = false;
      expect(await lifecycle.showRestriction(app), isTrue);
      expect(lifecycle.visible.value, isTrue);

      await expectLater(
        lifecycle.dismissRestriction(),
        throwsA(isA<PlatformException>()),
      );
      expect(dismissCalls, 1);

      failDismiss = false;
      await lifecycle.dismissRestriction();
      expect(dismissCalls, 2);
    },
  );
}
