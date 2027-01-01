import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

// Exercises the public tracker seam, not Windows APIs on a Linux test host.
class _ForegroundFixture extends NativeTracker {
  String source = 'windows:game.exe';
  @override
  bool get isWindows => true;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  void bindWindowsForeground(void Function()? onChanged) {}
  @override
  bool get isAndroid => false;
  @override
  Future<bool> hasAccess() async => true;
  @override
  ForegroundApp? foreground() => ForegroundApp(source, source);

  /// The site in the browser's address bar.
  String? host;

  /// Whether another address is being typed over [host].
  var typing = false;

  /// How long ago the text in the bar last changed.
  var typingIdle = Duration.zero;
  final askedForHost = <bool>[];
  var closedTabs = 0;
  @override
  Set<String> installedBrowsers() => const {'windows:new-browser.exe'};
  @override
  Future<WindowsActivityStatus> windowsActivity(
    int processId, {
    bool browser = false,
    int mediaProcessId = 0,
  }) async {
    askedForHost.add(browser);
    return WindowsActivityStatus(
      current: true,
      idle: Duration.zero,
      idleKnown: true,
      mediaAvailable: true,
      mediaPlaying: false,
      host: browser ? host : null,
      typing: browser && typing,
      typingIdle: typingIdle,
    );
  }

  @override
  Future<bool> closeBrowserTab(int processId) async {
    closedTabs++;
    return true;
  }
}

void main() {
  setUpAll(tzdata.initializeTimeZones);
  test('a blocked app stays blocked for the whole session, and tracking keeps running', () async {
    var now = DateTime.utc(2026, 11, 10, 10);
    final store = LocalStore.memory();
    final tracker = _ForegroundFixture();
    final controller = AppController(
      store: store,
      tracker: tracker,
      clock: () => now,
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(
        id: 'games',
        name: 'Games',
        sources: ['windows:game.exe', 'windows:other-game.exe'],
      ),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
    await controller.enableTracking();
    expect(controller.blockedSource, 'windows:game.exe');
    controller.dismissBlock();
    await controller.refresh();
    expect(controller.blockedSource, 'windows:game.exe');
    expect(controller.trackingEnabled, isTrue);
    tracker.source = 'windows:other-game.exe';
    await controller.refresh();
    expect(controller.blockedSource, 'windows:other-game.exe');
    now = now.add(const Duration(minutes: 5));
    tracker.source = 'windows:game.exe';
    await controller.refresh();
    expect(controller.blockedSource, 'windows:game.exe');
    expect(controller.websiteRestrictions().containsKey('allowed'), isFalse);
  });

  group('without the browser extension, the address bar is used', () {
    late DateTime now;
    late LocalStore store;
    late _ForegroundFixture tracker;
    late AppController controller;
    setUp(() async {
      now = DateTime.utc(2026, 11, 10, 10);
      store = LocalStore.memory();
      await store.saveSetting('tracking_enabled', 'true');
      tracker = _ForegroundFixture()
        ..source = 'windows:chrome.exe'
        ..host = 'youtube.com';
      controller = AppController(
        store: store,
        tracker: tracker,
        clock: () => now,
      );
      await controller.initialize(poll: false);
      controller.restrictWindowsApp = (_) async => true;
      // An hour of focus earlier today: 12 earned minutes.
      controller.history = [
        FocusSession(
          id: 'earlier',
          phase: SessionPhase.focus,
          start: DateTime.utc(2026, 11, 10, 8),
          end: DateTime.utc(2026, 11, 10, 9),
        ),
      ];
      await controller.saveRule(
        ActivityRule(id: 'video', name: 'Video', sources: ['web:youtube.com']),
      );
    });
    tearDown(() async {
      controller.dispose();
      await store.close();
    });

    test(
      'a blocked site\'s tab is closed once, and the browser stays usable',
      () async {
        await controller.refresh();
        expect(tracker.askedForHost.last, isTrue);
        expect(tracker.closedTabs, 0);
        await controller.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
        expect(tracker.closedTabs, 1);
        expect(controller.blockedSource, isNull);
        // The tab is still closing: no second tab is closed.
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
        expect(tracker.closedTabs, 1);
        // Another site is fine.
        tracker.host = 'example.com';
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
        expect(tracker.closedTabs, 1);
        expect(controller.blockedSource, isNull);
      },
    );

    for (final browser in ['vivaldi', 'arc', 'comet', 'new-browser']) {
      test('a blocked site is closed in $browser too', () async {
        tracker.source = 'windows:$browser.exe';
        await controller.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        await controller.refresh();
        expect(tracker.askedForHost.last, isTrue);
        expect(tracker.closedTabs, 1);
      });
    }

    test('an app that is no browser is never asked for a site', () async {
      tracker.source = 'windows:discord.exe';
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.refresh();
      expect(tracker.askedForHost.last, isFalse);
      expect(tracker.closedTabs, 0);
    });

    test('a rule covers the address a site moved to', () async {
      await controller.saveRule(
        ActivityRule(
          id: 'ai',
          name: 'AI',
          sources: ['web:copilot.microsoft.com'],
        ),
      );
      tracker.host = 'copilot.com';
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      expect(
        (controller.websiteRestrictions()['blocked'] as List).map(
          (site) => (site as Map)['domain'],
        ),
        containsAll(['copilot.microsoft.com', 'copilot.com']),
      );
      await controller.refresh();
      expect(tracker.closedTabs, 1);
    });

    Future<Duration> videoTime() async {
      await controller.reloadUsage();
      return controller.usage
          .where((u) => u.source == 'web:youtube.com')
          .fold<Duration>(
            Duration.zero,
            (sum, u) => sum + u.end.difference(u.start),
          );
    }

    Future<void> stay(Duration time) async {
      for (var i = 0; i < time.inSeconds; i++) {
        now = now.add(const Duration(seconds: 1));
        await controller.refresh();
      }
    }

    test(
      'a tab where another address is typed is not closed as the blocked site',
      () async {
        await controller.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        await controller.refresh();
        expect(tracker.closedTabs, 1);
        // A new tab: the address bar was last read on the closed site.
        tracker.typing = true;
        await stay(const Duration(seconds: 20));
        expect(tracker.closedTabs, 1);
        expect(controller.blockedSource, isNull);
        expect(await videoTime(), Duration.zero);
        // The address leads to the blocked site after all.
        tracker.typing = false;
        await controller.refresh();
        expect(tracker.closedTabs, 2);
      },
    );

    test('a bar left cleared or half-typed hides a blocked site for 5 seconds '
        'at most', () async {
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      tracker.typing = true;
      tracker.typingIdle = const Duration(milliseconds: 4999);
      await controller.refresh();
      expect(tracker.closedTabs, 0);
      tracker.typingIdle = AppController.typingGrace;
      await controller.refresh();
      expect(tracker.closedTabs, 1);
    });

    test('a site under a bar left half-typed goes on counting', () async {
      tracker.typing = true;
      tracker.typingIdle = const Duration(minutes: 1);
      await stay(const Duration(seconds: 30));
      expect(
        await videoTime(),
        greaterThanOrEqualTo(const Duration(seconds: 28)),
      );
    });

    test('a blocked site under a stale bar is what strict mode reads', () async {
      await controller.setStrictMode(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      tracker.typing = true;
      tracker.typingIdle = const Duration(minutes: 1);
      await stay(const Duration(seconds: 12));
      expect(tracker.closedTabs, greaterThan(1));
      expect(controller.restrictionForSource('windows:chrome.exe'), isNull);
    });

    test('dismissing when nothing is blocked tells nobody', () async {
      await controller.refresh();
      expect(controller.blockedSource, isNull);
      var told = 0;
      controller.addListener(() => told++);
      controller.dismissBlock();
      controller.dismissBlock();
      expect(told, 0);
      controller.blockedSource = 'windows:game.exe';
      controller.blockMessage = 'Lock hours';
      controller.dismissBlock();
      expect(told, 1);
      expect(controller.blockedSource, isNull);
      expect(controller.blockMessage, isNull);
    });

    test('stopping tracking with nothing blocked still tells the app', () async {
      var told = 0;
      controller.addListener(() => told++);
      await controller.disableTracking();
      expect(controller.trackingEnabled, isFalse);
      expect(told, greaterThan(0));
    });

    test('an open site still counts while the next address is typed', () async {
      await stay(const Duration(seconds: 5));
      tracker.typing = true;
      await stay(const Duration(seconds: 5));
      expect(
        await videoTime(),
        greaterThanOrEqualTo(const Duration(seconds: 9)),
      );
      expect(tracker.closedTabs, 0);
    });

    test('time on a site counts toward its daily limit', () async {
      await controller.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          focusBlock: false,
          dailyMinutes: 1,
        ),
      );
      for (var i = 0; i < 55; i++) {
        await controller.refresh();
        now = now.add(const Duration(seconds: 1));
      }
      expect(tracker.closedTabs, 0);
      for (var i = 0; i < 15; i++) {
        await controller.refresh();
        now = now.add(const Duration(seconds: 1));
      }
      await controller.reloadUsage();
      expect(
        controller.usage
            .where((u) => u.source == 'web:youtube.com')
            .fold(Duration.zero, (sum, u) => sum + u.end.difference(u.start)),
        greaterThanOrEqualTo(const Duration(minutes: 1)),
      );
      expect(tracker.closedTabs, greaterThan(0));
    });

    test(
      'strict mode does not block a browser whose sites it can read',
      () async {
        await controller.setStrictMode(true);
        await controller.startSession(
          const Duration(minutes: 25),
          SessionPhase.focus,
        );
        tracker.host = 'example.com';
        for (var i = 0; i < 12; i++) {
          now = now.add(const Duration(seconds: 1));
          await controller.refresh();
        }
        expect(controller.restrictionForSource('windows:chrome.exe'), isNull);
      },
    );
  });
}
