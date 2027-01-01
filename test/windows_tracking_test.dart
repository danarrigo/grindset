import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/platform/windows_browsers.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Alerts extends CompletionAlerts {
  _Alerts() : super(android: false);
  final problems = <String>[];
  @override
  Future<void> showTrackingProblem(String error) async => problems.add(error);
}

class _Windows extends NativeTracker {
  String source = 'windows:player.exe';
  Object? fail;
  int browserScans = 0;
  @override
  bool get isWindows => true;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  bool get isAndroid => false;
  @override
  Set<String> installedBrowsers() {
    browserScans++;
    return const {'windows:chrome.exe'};
  }
  @override
  ForegroundApp foreground() {
    if (fail case final error?) throw error;
    return ForegroundApp(source, 'Test foreground app', processId: 42);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  test('browsers registered with variables in their path are found', () {
    for (final (command, source) in [
      (r'"%LOCALAPPDATA%\Vivaldi\Application\vivaldi.exe"', 'vivaldi.exe'),
      (r'%ProgramFiles%\Zen Browser\zen.exe', 'zen.exe'),
      (r'"%ProgramFiles(x86)%\Brave\Brave.exe" --single', 'brave.exe'),
      (r'"C:\Program Files\Mozilla Firefox\firefox.exe"', 'firefox.exe'),
    ]) {
      expect(browserSource(command), 'windows:$source', reason: command);
    }
    expect(browserSource(r'%BROWSER%'), isNull);
    // RRF_RT_REG_SZ, RRF_RT_REG_EXPAND_SZ and RRF_NOEXPAND.
    expect(browserCommandFlags, 0x2 | 0x4 | 0x10000000);
  });
  late LocalStore store;
  late AppController controller;
  late DateTime now;
  late bool current;
  late bool playing;
  late bool mediaAvailable;
  late Duration idle;
  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    current = true;
    playing = false;
    mediaAvailable = true;
    idle = Duration.zero;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
          expect(call.method, 'activityState');
          expect((call.arguments as Map)['pid'], 42);
          return {
            'current': current,
            'idleMs': idle.inMilliseconds,
            'idleKnown': true,
            'mediaAvailable': mediaAvailable,
            'mediaPlaying': playing,
          };
        });
    store = LocalStore.memory();
    await store.saveSetting('tracking_enabled', 'true');
    controller = AppController(
      store: store,
      tracker: _Windows(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.windowsChannel, null);
  });

  Future<void> sample() async {
    await controller.refresh();
    now = now.add(const Duration(seconds: 1));
    await controller.refresh();
    await controller.reloadUsage();
  }

  test('a restart does not invent activity for the gap', () async {
    await sample();
    final recorded = controller.deviceUsage(controller.deviceId);
    controller.dispose();
    now = now.add(const Duration(minutes: 2));
    controller = AppController(
      store: store,
      tracker: _Windows(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.refresh();
    expect(controller.deviceUsage(controller.deviceId), recorded);
  });

  test('a tracking problem is one notification when it starts', () async {
    controller.dispose();
    final tracker = _Windows();
    final alerts = _Alerts();
    controller = AppController(
      store: store,
      tracker: tracker,
      clock: () => now,
      completionAlerts: alerts,
    );
    await controller.initialize(poll: false);
    await controller.refresh();
    expect(alerts.problems, isEmpty);
    tracker.fail = StateError('no foreground window');
    await controller.refresh();
    await controller.refresh();
    expect(alerts.problems, hasLength(1));
    expect(alerts.problems.single, contains('no foreground window'));
    expect(alerts.problems.single, isNot(contains('Bad state')));
    tracker.fail = null;
    await controller.refresh();
    expect(controller.trackingError, isNull);
    tracker.fail = StateError('again');
    await controller.refresh();
    expect(alerts.problems, hasLength(2));
  });

  test(
    'returning to a blocked desktop app shows the interruption again',
    () async {
      controller.dispose();
      final tracker = _Windows()..source = 'windows:discord.exe';
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await controller.saveRule(
        ActivityRule(
          id: 'discord',
          name: 'Discord',
          sources: ['windows:discord.exe'],
        ),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      var interruptions = 0;
      controller.showBlock = () async {
        interruptions++;
      };
      await sample();
      expect(interruptions, 1);
      tracker.source = 'windows:grindset.exe';
      await sample();
      tracker.source = 'windows:discord.exe';
      await sample();
      expect(interruptions, 2);
    },
  );

  test('fast reentry is enforced even before an own-window accounting sample, independent of idle', () async {
    final tracker = controller.tracker as _Windows;
    tracker.source = 'windows:discord.exe';
    await controller.saveRule(
      ActivityRule(
        id: 'discord',
        name: 'Discord',
        sources: ['windows:discord.exe'],
      ),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    idle = const Duration(minutes: 4);
    var enforcement = 0;
    controller.restrictWindowsApp = (app) async {
      expect(app.source, 'windows:discord.exe');
      expect(app.processId, 42);
      enforcement++;
      return true;
    };
    await controller.refresh();
    await controller.refresh();
    expect(enforcement, 2);
    expect(controller.blockedSource, 'windows:discord.exe');
    expect(controller.deviceUsage(controller.deviceId), Duration.zero);
    tracker.source = 'windows:grindset.exe';
    await controller.refresh();
    expect(controller.blockedSource, 'windows:discord.exe');
  });

  test(
    'a foreground change arriving during presentation is not dropped',
    () async {
      final tracker = controller.tracker as _Windows;
      tracker.source = 'windows:discord.exe';
      await controller.saveRule(
        ActivityRule(
          id: 'discord',
          name: 'Discord',
          sources: ['windows:discord.exe'],
        ),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final started = Completer<void>();
      final finish = Completer<bool>();
      controller.restrictWindowsApp = (_) {
        started.complete();
        return finish.future;
      };
      final refresh = controller.refresh();
      await started.future;
      tracker.source = 'windows:allowed.exe';
      controller.requestForegroundCheck();
      finish.complete(true);
      await refresh;
      await Future<void>.delayed(Duration.zero);
      expect(controller.blockedSource, isNull);
    },
  );

  test('health confirms only a successful native presentation, not an attempted one', () async {
    (controller.tracker as _Windows).source = 'windows:discord.exe';
    await controller.saveRule(
      ActivityRule(
        id: 'discord',
        name: 'Discord',
        sources: ['windows:discord.exe'],
      ),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    controller.restrictWindowsApp = (_) async => false;
    await controller.refresh();
    expect(controller.lastVerifiedWindowsBlockAt, isNull);
    controller.restrictWindowsApp = (_) async => true;
    await controller.refresh();
    expect(controller.lastVerifiedWindowsBlockAt, now);
    expect(controller.lastVerifiedWindowsBlockSource, 'windows:discord.exe');
  });

  test(
    'inactive foreground applications are not counted after the idle threshold',
    () async {
      idle = const Duration(minutes: 4);
      await sample();
      expect(controller.deviceUsage(controller.deviceId), Duration.zero);
    },
  );

  test(
    'foreground playback still counts when there has been no recent input',
    () async {
      idle = const Duration(minutes: 4);
      playing = true;
      await sample();
      expect(
        controller.deviceUsage(controller.deviceId),
        const Duration(seconds: 1),
      );
    },
  );

  test(
    'unavailable media detection does not silently discard a playing video',
    () async {
      idle = const Duration(minutes: 4);
      mediaAvailable = false;
      await sample();
      expect(
        controller.deviceUsage(controller.deviceId),
        const Duration(seconds: 1),
      );
    },
  );

  test(
    'a foreground race cannot attribute another application to the old process',
    () async {
      current = false;
      await sample();
      expect(controller.deviceUsage(controller.deviceId), Duration.zero);
    },
  );

  test(
    'a site, typing, a new tab and an unreadable address bar are told apart',
    () async {
      Future<(String?, bool, bool)> read(Object? host, bool typing) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              NativeTracker.windowsChannel,
              (_) async => {'current': true, 'host': host, 'typing': typing},
            );
        final status = await _Windows().windowsActivity(42, browser: true);
        return (status.host, status.newTab, status.typing);
      }

      expect(await read('www.video.test', false), ('video.test', false, false));
      expect(await read('video.test', true), ('video.test', false, true));
      expect(await read('', false), (null, true, false));
      expect(await read(null, false), (null, false, false));
    },
  );

  test('how long the address bar was left alone comes with typing', () async {
    for (final (sent, idle) in [
      (6000, const Duration(seconds: 6)),
      (null, Duration.zero),
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            NativeTracker.windowsChannel,
            (_) async => {
              'current': true,
              'host': 'video.test',
              'typing': true,
              'typingIdleMs': ?sent,
            },
          );
      final status = await _Windows().windowsActivity(42, browser: true);
      expect(status.typingIdle, idle);
    }
  });

  test(
    'disabling tracking while windowsActivity is awaiting does not block or record',
    () async {
      final gate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method == 'activityState') {
              await gate.future;
              return {
                'current': true,
                'idleMs': 0,
                'idleKnown': true,
                'mediaAvailable': true,
                'mediaPlaying': false,
              };
            }
            return true;
          });
      await controller.saveRule(
        ActivityRule(
          id: 'player',
          name: 'Player',
          sources: ['windows:player.exe'],
        ),
      );
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      var restricted = 0;
      controller.restrictWindowsApp = (_) async {
        restricted++;
        return true;
      };
      final pending = controller.refresh();
      await controller.disableTracking(notifyNative: false);
      gate.complete();
      await pending;
      expect(restricted, 0);
      expect(controller.blockedSource, isNull);
      expect(controller.deviceUsage(controller.deviceId), Duration.zero);
    },
  );

  test(
    'disposing mid-refresh does not fire a post-dispose tracking alert',
    () async {
      controller.dispose();
      final alerts = _Alerts();
      final gate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method == 'activityState') {
              await gate.future;
              throw StateError('closed');
            }
            return true;
          });
      controller = AppController(
        store: store,
        tracker: _Windows(),
        clock: () => now,
        completionAlerts: alerts,
      );
      await controller.initialize(poll: false);
      final pending = controller.refresh();
      controller.dispose();
      gate.complete();
      await pending;
      expect(alerts.problems, isEmpty);
    },
  );

  test(
    'prepareForReset recovers if disableTracking fails',
    () async {
      controller.dispose();
      var failWatchOff = true;
      final tracker = _FailingWatchOff(() => failWatchOff);
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      await expectLater(controller.prepareForReset(), throwsStateError);
      // Controller is not wedged in _resetting: tracking & refresh work again.
      failWatchOff = false;
      await controller.enableTracking();
      expect(controller.runtimeCheckedAt, now);
    },
  );

  test(
    'skips windowsActivity IPC while Grindset itself is in the foreground',
    () async {
      var activityCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
            if (call.method == 'activityState') activityCalls++;
            return {
              'current': true,
              'idleMs': 0,
              'idleKnown': true,
              'mediaAvailable': true,
              'mediaPlaying': false,
            };
          });
      final tracker = controller.tracker as _Windows;
      tracker.source = 'windows:grindset.exe';
      await controller.refresh();
      expect(activityCalls, 0);
      expect(controller.runtimeCheckedAt, now);
      tracker.source = 'windows:player.exe';
      await controller.refresh();
      expect(activityCalls, 1);
    },
  );

  test(
    'caches installed browsers across foreground switches and skips idle rebuilds',
    () async {
      final tracker = controller.tracker as _Windows;
      tracker.source = 'windows:grindset.exe';
      await controller.refresh();
      expect(tracker.browserScans, 1);

      var notifications = 0;
      controller.addListener(() => notifications++);
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
      }
      expect(notifications, 0);

      tracker.source = 'windows:player.exe';
      await controller.refresh();
      tracker.source = 'windows:grindset.exe';
      await controller.refresh();
      expect(tracker.browserScans, 1);

      now = now.add(const Duration(minutes: 11));
      tracker.source = 'windows:player.exe';
      await controller.refresh();
      expect(tracker.browserScans, 2);
    },
  );
}

class _FailingWatchOff extends _Windows {
  _FailingWatchOff(this.shouldFail);
  final bool Function() shouldFail;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async {
    if (!enabled && shouldFail()) throw StateError('watch off failed');
    return true;
  }
}
