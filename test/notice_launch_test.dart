import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/completion_alerts.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _Android extends NativeTracker {
  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
}

const _breakPress = {
  'notificationId': 4302,
  'actionId': 'timer_break',
  'payload': 'timer',
  'notificationResponseType': 1,
};
const _timerNotice = {
  'notificationId': 4302,
  'actionId': null,
  'payload': 'timer',
  'notificationResponseType': 0,
};
const _downloadPress = {
  'notificationId': 4307,
  'actionId': 'update_download',
  'payload': 'update:1.13.0',
  'notificationResponseType': 1,
};
const _updateNotice = {
  'notificationId': 4307,
  'actionId': null,
  'payload': 'update:1.13.0',
  'notificationResponseType': 0,
};

// Source: review fix 1. A press on a notice is acted on exactly once, whether
// it starts Grindset, reaches its open screen, or opens a new screen on the
// engine the tracking service kept running.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late LocalStore store;
  AppController? controller;
  // The intent of Grindset's current screen, as the plugin reads it: the
  // press that opened it, or null when it was opened another way.
  Map<String, Object?>? intent;
  Completer<void>? askGate;
  late int asks;
  late int handled;
  late List<SessionPhase?> timer;
  late List<(String, bool)> updates;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    intent = null;
    askGate = null;
    asks = 0;
    handled = 0;
    timer = [];
    updates = [];
    store = LocalStore.memory();
    messenger.setMockMethodCallHandler(plugin, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'getNotificationAppLaunchDetails':
          asks++;
          await askGate?.future;
          return {
            'notificationLaunchedApp': intent != null,
            'notificationResponse': ?intent,
          };
        case 'areNotificationsEnabled':
        case 'canScheduleExactNotifications':
          return true;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(NativeTracker.channel, (call) async {
      switch (call.method) {
        case 'initializeTracking':
        case 'trackingStatus':
          return {
            'enabled': false,
            'running': false,
            'blockingEnabled': false,
            'error': null,
          };
        case 'launchHandled':
          handled++;
          intent = null;
          return null;
        case 'appDetails':
          return <String, Object>{};
        case 'readUsage':
        case 'foregroundSources':
          return <Object>[];
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    controller?.dispose();
    controller = null;
    await store.close();
    messenger.setMockMethodCallHandler(plugin, null);
    messenger.setMockMethodCallHandler(NativeTracker.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  // Like main(): the controller first, then the notices' handlers.
  Future<void> startGrindset() async {
    final app = controller = AppController(
      store: store,
      tracker: _Android(),
      completionAlerts: CompletionAlerts(android: true),
    );
    await app.initialize(poll: false);
    final alerts = app.completionAlerts!;
    await alerts.bindTimerActions(timer.add);
    await alerts.bindUpdateActions(
      (version, {required download}) => updates.add((version, download)),
    );
  }

  Future<void> send(MethodChannel channel, MethodCall call) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(call),
        (_) {},
      );

  // The plugin's onNewIntent: it tells Dart, then keeps the intent.
  Future<void> pressOnOpenScreen(Map<String, Object?> press) async {
    await send(plugin, MethodCall('didReceiveNotificationResponse', press));
    intent = press;
    await pumpEventQueue();
  }

  // MainActivity.onCreate on an engine that was already running.
  Future<void> newScreen(Map<String, Object?>? press) async {
    intent = press;
    await send(NativeTracker.channel, const MethodCall('activityCreated'));
    await pumpEventQueue();
  }

  void expectHeard(Map<String, Object?> press) {
    switch (press) {
      case _breakPress:
        expect(timer, [SessionPhase.rest]);
      case _timerNotice:
        expect(timer, [null]);
      case _downloadPress:
        expect(updates, [('1.13.0', true)]);
      case _updateNotice:
        expect(updates, [('1.13.0', false)]);
    }
    expect(timer.length + updates.length, 1);
  }

  // Grindset opened later from the launcher or from Recents, or the screen
  // resumed or turned: Android creates no screen, or one with no press.
  Future<void> reopenLater() async {
    await newScreen(null);
    await controller!.completionAlerts!.bindTimerActions(timer.add);
    await controller!.completionAlerts!.bindUpdateActions(
      (version, {required download}) => updates.add((version, download)),
    );
  }

  for (final press in [
    _breakPress,
    _timerNotice,
    _downloadPress,
    _updateNotice,
  ]) {
    final name = '${press['payload']} ${press['actionId'] ?? 'notice'}';

    test('(a) $name that starts Grindset is acted on once', () async {
      intent = press;
      await startGrindset();
      expectHeard(press);
      expect(handled, 1);
      await reopenLater();
      expectHeard(press);
    });

    test('(a) $name that starts Grindset after the tracking service '
        'started its engine is acted on once, though Android also says a '
        'screen opened', () async {
      intent = press;
      // Android's message reaches Dart before the notices' handlers exist,
      // and again after, as soon as Dart listens on the channel.
      await send(NativeTracker.channel, const MethodCall('activityCreated'));
      await startGrindset();
      await send(NativeTracker.channel, const MethodCall('activityCreated'));
      await pumpEventQueue();
      expectHeard(press);
      expect(handled, 1);
    });

    test(
      '(b) $name on an open or background screen is acted on once',
      () async {
        await startGrindset();
        await pressOnOpenScreen(press);
        expectHeard(press);
        await reopenLater();
        expectHeard(press);
        expect(intent, isNull, reason: 'Android forgets the press');
      },
    );

    test('(b) $name heard while Dart asks for launch details is acted on '
        'once', () async {
      await startGrindset();
      askGate = Completer<void>();
      final before = asks;
      final asking = send(
        NativeTracker.channel,
        const MethodCall('activityCreated'),
      );
      await pumpEventQueue();
      expect(asks, before + 1);
      await pressOnOpenScreen(press);
      askGate!.complete();
      await asking;
      await pumpEventQueue();
      expectHeard(press);
    });

    test('(c) $name that opens a new screen on the running engine is acted '
        'on once', () async {
      await startGrindset();
      expect(timer.length + updates.length, 0);
      await newScreen(press);
      expectHeard(press);
      expect(handled, 1);
      await send(NativeTracker.channel, const MethodCall('activityCreated'));
      await pumpEventQueue();
      await reopenLater();
      expectHeard(press);
    });

    test('(d) $name after Android stopped Grindset in the background is '
        'acted on once', () async {
      final app = controller = AppController(
        store: store,
        tracker: _Android(),
        completionAlerts: CompletionAlerts(android: true),
      );
      await app.initialize(poll: false);
      intent = press;
      await send(plugin, MethodCall('didReceiveNotificationResponse', press));
      await pumpEventQueue();
      final alerts = app.completionAlerts!;
      await alerts.bindTimerActions(timer.add);
      await alerts.bindUpdateActions(
        (version, {required download}) => updates.add((version, download)),
      );
      await pumpEventQueue();
      expectHeard(press);
      await reopenLater();
      expectHeard(press);
    });
  }

  test('(d) an update press that arrives when only the timer is bound is '
      'acted on once, when the update is bound', () async {
    final app = controller = AppController(
      store: store,
      tracker: _Android(),
      completionAlerts: CompletionAlerts(android: true),
    );
    await app.initialize(poll: false);
    final alerts = app.completionAlerts!;
    await alerts.bindTimerActions(timer.add);
    intent = _downloadPress;
    await send(
      plugin,
      MethodCall('didReceiveNotificationResponse', _downloadPress),
    );
    await pumpEventQueue();
    expect(updates, isEmpty);
    await alerts.bindUpdateActions(
      (version, {required download}) => updates.add((version, download)),
    );
    await pumpEventQueue();
    expectHeard(_downloadPress);
    await reopenLater();
    expectHeard(_downloadPress);
  });

  test('(c) a second press after the first, each on a new screen, is acted '
      'on too', () async {
    await startGrindset();
    await newScreen(_breakPress);
    await newScreen(_downloadPress);
    await newScreen(null);
    expect(timer, [SessionPhase.rest]);
    expect(updates, [('1.13.0', true)]);
    expect(handled, 2);
  });

  test(
    'a press for a notice whose handler is not bound yet waits for it',
    () async {
      final alerts = CompletionAlerts(android: true);
      intent = _downloadPress;
      await alerts.bindTimerActions(timer.add);
      await alerts.activityCreated();
      expect(handled, 0);
      expect(intent, _downloadPress);
      await alerts.bindUpdateActions(
        (version, {required download}) => updates.add((version, download)),
      );
      expectHeard(_downloadPress);
      expect(handled, 1);
    },
  );
}
