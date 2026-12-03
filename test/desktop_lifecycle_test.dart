import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockin/platform/desktop_lifecycle.dart';
import 'package:lockin/platform/native_tracker.dart';
import 'package:launch_at_startup/launch_at_startup.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  const trayChannel = MethodChannel('tray_manager');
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

  const app = ForegroundApp('windows:discord.exe', 'Discord', processId: 42);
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

  // Source: "there should be like something showing how much earned minutes
  // already"; the captain chose the Windows tray icon's hover among its places.
  test(
    'the tray hover follows the balance and gets its own text back',
    () async {
      final hovers = <Object?>[];
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setToolTip') {
          hovers.add((call.arguments as Map)['toolTip']);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(trayChannel, null));
      final lifecycle = DesktopLifecycle(
        quit: () async {},
        manageStartup: false,
      );
      // No rule blocks anything: the hover set at startup stays.
      await lifecycle.setTrayHover(null);
      await lifecycle.setTrayHover('Grindset - 12 min of earned time left');
      await lifecycle.setTrayHover('Grindset - 12 min of earned time left');
      await lifecycle.setTrayHover(null);
      expect(hovers, [
        'Grindset - 12 min of earned time left',
        'Grindset - foreground activity and focus',
      ]);
    },
  );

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
        messenger.setMockMethodCallHandler(trayChannel, (_) async => null);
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
          for (final channel in [windowChannel, trayChannel, screenChannel]) {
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
          expect(calls, containsAllInOrder(['show', 'restore', 'focus']));
        }
      },
    );
  }
}
