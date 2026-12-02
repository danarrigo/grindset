// Source: "an app in any rule basically needs to be earned to be able to
// used ... even if rule is 1 hr and i still have 1 hr left i cant use".
import 'package:flutter_test/flutter_test.dart';
import 'package:lockin/app_controller.dart';
import 'package:lockin/core/activity.dart';
import 'package:lockin/core/focus_session.dart';
import 'package:lockin/data/local_store.dart';
import 'package:lockin/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  // Tuesday 2026-11-10, 10:00 UTC.
  late DateTime now;
  late LocalStore store;
  late AppController c;
  var ids = 0;

  Future<void> use(
    String source,
    int fromMinute,
    int minutes, {
    String device = 'pc',
  }) async {
    final start = DateTime.utc(2026, 11, 10, 0, fromMinute);
    await store.putUsage(
      UsageInterval(
        id: 'u${ids++}',
        deviceId: device,
        source: source,
        start: start,
        end: start.add(Duration(minutes: minutes)),
      ),
    );
    await c.reloadUsage();
  }

  void focused(int minutes) {
    c.history = [
      ...c.history,
      FocusSession(
        id: 'f${ids++}',
        phase: SessionPhase.focus,
        start: DateTime.utc(2026, 11, 10, 1),
        end: DateTime.utc(2026, 11, 10, 1, minutes),
      ),
    ];
  }

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    store = LocalStore.memory();
    c = AppController(store: store, tracker: NativeTracker(), clock: () => now);
    await c.initialize(poll: false);
    await c.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com', 'android:com.google.android.youtube'],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    await c.saveRule(
      ActivityRule(
        id: 'work',
        name: 'Work',
        sources: ['web:docs.test'],
        focusBlock: false,
      ),
    );
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });

  test(
    'a rule with its whole hour left stays shut until time is earned',
    () async {
      expect(
        c.restrictionForSource('web:youtube.com'),
        AppController.noEarnedTime,
      );
      expect(
        c.restrictionForSource('android:com.google.android.youtube'),
        AppController.noEarnedTime,
      );
      // The same words reach the browser page, which has no earned field now.
      c.trackingEnabled = true;
      final blocked = c.websiteRestrictions();
      expect(blocked.containsKey('earned'), isFalse);
      expect(
        (blocked['blocked'] as List).single,
        containsPair('domain', 'youtube.com'),
      );
      expect(c.restrictionForSource('web:unlisted.test'), isNull);
    },
  );

  test('earned minutes open it, and using it counts them down', () async {
    focused(50);
    expect(c.earnedLeft, 10);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await use('web:youtube.com', 8 * 60, 4);
    expect(c.earnedLeft, 6);
    await use('android:com.google.android.youtube', 9 * 60, 6);
    expect(c.earnedLeft, 0);
    // Only 10 of the rule's 60 minutes are used.
    expect(
      c.restrictionForSource('web:youtube.com'),
      AppController.noEarnedTime,
    );
  });

  test('the same minutes on two devices count once', () async {
    focused(50);
    await use('web:youtube.com', 8 * 60, 4, device: 'pc');
    await use('android:com.google.android.youtube', 8 * 60, 4, device: 'phone');
    expect(c.earnedLeft, 6);
  });

  test('earned minutes never open an app past its rule', () async {
    focused(300);
    expect(c.earnedLeft, 60);
    await use('web:youtube.com', 8 * 60, 60);
    expect(c.earnedLeft, 0);
    // More earned time later in the day: the limit still holds.
    focused(300);
    expect(c.earnedLeft, greaterThan(0));
    expect(c.restrictionForSource('web:youtube.com'), 'Daily budget reached');
    expect(c.blockSpan('web:youtube.com')?.label, 'Daily limit reached');
  });

  test('a tracked-only rule stays open with no earned time', () async {
    await c.saveRule(
      ActivityRule(
        id: 'watch',
        name: 'Watch',
        sources: ['web:tracked.test'],
        focusBlock: false,
      ),
    );
    expect(c.earnedLeft, 0);
    expect(c.restrictionForSource('web:tracked.test'), isNull);
    // Its time does not use up earned minutes either.
    focused(50);
    await use('web:tracked.test', 8 * 60, 30);
    expect(c.earnedLeft, 10);
  });

  test('during a focus session every blocking rule app is shut', () async {
    focused(50);
    expect(c.restrictionForSource('web:youtube.com'), isNull);
    await c.startSession(const Duration(minutes: 25), SessionPhase.focus);
    expect(
      c.restrictionForSource('web:youtube.com'),
      AppController.noEarnedTime,
    );
    expect(c.restrictionForSource('web:docs.test'), isNull);
  });

  test(
    'an AI pass or a break opens it at 0 and is paid back from later focus',
    () async {
      c.askAi =
          ({
            required what,
            required because,
            required reason,
            required localTime,
            required unlocksToday,
          }) async {
            expect(because, 'because no earned time is left');
            return (allow: true, message: 'Okay.', minutes: 10);
          };
      expect(c.canAskForPass('web:youtube.com'), isTrue);
      await c.requestPass(
        'web:youtube.com',
        name: 'youtube.com',
        reason: 'Class',
      );
      expect(c.restrictionForSource('web:youtube.com'), isNull);
      await use('web:youtube.com', 9 * 60 + 55, 5);
      expect(c.earnedLeft, 0);
      // 50 focused minutes earn 10; 5 of them pay for the pass.
      focused(50);
      expect(c.earnedLeft, 5);
    },
  );
}
