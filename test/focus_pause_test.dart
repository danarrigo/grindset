import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/data/shared_state.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/focus_screen.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  var now = DateTime.utc(2026, 11, 10, 10);
  late LocalStore store;
  late AppController controller;
  const game = 'web:game.test';

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    store = LocalStore.memory();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(id: 'games', name: 'Games', sources: [game]),
    );
    await controller.startSession(
      const Duration(minutes: 25),
      SessionPhase.focus,
    );
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });

  test(
    'a paused session keeps blocking and resumes with the time left',
    () async {
      now = now.add(const Duration(minutes: 10));
      await controller.pauseSession();
      expect(controller.pausedFocus!.left, const Duration(minutes: 15));
      expect(controller.session!.running(now), isFalse);
      expect(controller.focusing, isTrue);
      expect(
        controller.restrictionForSource(game),
        'Focus session in progress',
      );
      expect(controller.blockingNow, 'during your focus session');

      // Paused time is not focus time.
      now = now.add(const Duration(minutes: 30));
      expect(controller.focusedToday, const Duration(minutes: 10));
      expect(controller.pausedFocus!.left, const Duration(minutes: 15));

      await controller.resumeSession();
      expect(controller.pausedFocus, isNull);
      expect(controller.session!.remaining(now), const Duration(minutes: 15));
      expect(controller.history.map((s) => s.rootId).toSet(), hasLength(1));
      expect(controller.history, hasLength(2));

      now = now.add(const Duration(minutes: 15));
      expect(controller.focusing, isFalse);
      expect(controller.restrictionForSource(game), isNull);
      expect(controller.focusedToday, const Duration(minutes: 25));
    },
  );

  test('ending a paused session stops blocking', () async {
    now = now.add(const Duration(minutes: 5));
    await controller.pauseSession();
    await controller.endSession();
    expect(controller.pausedFocus, isNull);
    expect(controller.focusing, isFalse);
    expect(controller.restrictionForSource(game), isNull);
  });

  test('strict mode allows a pause but not ending it', () async {
    await controller.setStrictMode(true);
    now = now.add(const Duration(minutes: 5));
    await controller.pauseSession();
    expect(controller.strictLock, 'during your focus session');
    await expectLater(
      controller.endSession(),
      throwsA(isA<StrictModeLocked>()),
    );
    expect(controller.pausedFocus, isNotNull);
  });

  for (final strict in [false, true]) {
    test(
      'a session paused for 15 minutes ends by itself${strict ? ' in strict mode' : ''}',
      () async {
        if (strict) await controller.setStrictMode(true);
        now = now.add(const Duration(minutes: 5));
        await controller.pauseSession();
        final pausedAt = now;
        now = pausedAt.add(const Duration(minutes: 14, seconds: 59));
        await controller.refresh();
        expect(controller.pausedFocus, isNotNull);
        expect(controller.focusing, isTrue);

        now = pausedAt.add(AppController.pauseLimit);
        await controller.refresh();
        expect(controller.pausedFocus, isNull);
        expect(controller.focusing, isFalse);
        expect(controller.strictLock, isNull);
        expect(
          controller.restrictionForSource(game),
          isNot('Focus session in progress'),
        );
        // The five focused minutes before the pause stay in history.
        expect(
          controller.history
              .where((s) => s.phase == SessionPhase.focus)
              .map((s) => s.end.difference(s.start)),
          [const Duration(minutes: 5)],
        );
        expect(await store.setting('paused_focus'), isNull);
      },
    );
  }

  group('two devices end the same long pause', () {
    // Shared state as the server keeps it: a change applies only over the
    // revision it was based on.
    final server = <String, Map<String, dynamic>>{};
    var revision = 0;
    late LocalStore otherStore;
    late AppController other;

    Future<void> push(SharedState shared) async {
      for (final change in await shared.pending()) {
        final key = '${change.kind}/${change.id}';
        final current = server[key];
        final applied = (current?['revision'] ?? 0) == change.baseRevision;
        if (applied) {
          server[key] = {
            'kind': change.kind,
            'id': change.id,
            'revision': ++revision,
            'value': change.value,
          };
        }
        await shared.accept(change, applied: applied, record: server[key]!);
      }
    }

    Future<void> pull(AppController device) async {
      for (final record in server.values) {
        await device.sharedState.receive(record);
      }
      await device.reloadSharedState();
    }

    setUp(() async {
      server.clear();
      revision = 0;
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      otherStore = LocalStore.memory();
      other = AppController(
        store: otherStore,
        tracker: NativeTracker(),
        clock: () => now,
      );
      addTearDown(() async {
        other.dispose();
        await otherStore.close();
      });
      await other.initialize(poll: false);
      now = now.add(const Duration(minutes: 5));
      await controller.pauseSession();
      await push(controller.sharedState);
      await push(other.sharedState);
      await pull(other);
      expect(other.pausedFocus!.left, const Duration(minutes: 20));
      expect(await other.sharedState.pending(), isEmpty);
      now = now.add(AppController.pauseLimit);
    });

    test('without a false notice on the device that confirms second', () async {
      await controller.refresh();
      await other.refresh();
      expect(other.pausedFocus, isNull);
      await push(controller.sharedState);
      final ended = server['focus/active']!['revision'];
      await push(other.sharedState);
      // The second end was not applied: the first already ended it.
      expect(server['focus/active']!['revision'], ended);
      expect(await otherStore.setting('shared_notice'), anyOf(isNull, ''));
      expect(await other.sharedState.pending(), isEmpty);
      await other.reloadSharedState();
      expect(other.focusing, isFalse);
      expect(
        other.history
            .where((s) => s.phase == SessionPhase.focus)
            .map((s) => s.end.difference(s.start)),
        [const Duration(minutes: 5)],
      );
    });

    test(
      'a different change on the other device still shows the notice',
      () async {
        await controller.refresh();
        await other.resumeSession();
        await push(controller.sharedState);
        await push(other.sharedState);
        expect(
          await otherStore.setting('shared_notice'),
          contains('another device'),
        );
      },
    );
  });

  test('a pause that ran out while closed ends on the next start', () async {
    now = now.add(const Duration(minutes: 5));
    await controller.pauseSession();
    controller.dispose();
    now = now.add(const Duration(minutes: 20));
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    await controller.refresh();
    expect(controller.pausedFocus, isNull);
    expect(controller.focusing, isFalse);
  });

  test(
    'a new session waits until the paused one is resumed or ended',
    () async {
      now = now.add(const Duration(minutes: 5));
      await controller.pauseSession();
      await expectLater(
        controller.startSession(const Duration(minutes: 5), SessionPhase.rest),
        throwsStateError,
      );
    },
  );

  test('a pause survives a restart', () async {
    now = now.add(const Duration(minutes: 5));
    await controller.pauseSession();
    controller.dispose();
    controller = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    expect(controller.pausedFocus!.left, const Duration(minutes: 20));
    expect(controller.restrictionForSource(game), 'Focus session in progress');
  });

  testWidgets('the Focus page offers Pause while running and Resume paused', (
    tester,
  ) async {
    var paused = 0, resumed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FocusScreen(
            remaining: const Duration(minutes: 10),
            running: true,
            actionLabel: 'End session',
            onAction: () {},
            onMenu: () {},
            onPause: () => paused++,
          ),
        ),
      ),
    );
    expect(find.text('Resume'), findsNothing);
    await tester.tap(find.text('Pause'));
    expect(paused, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FocusScreen(
            remaining: const Duration(minutes: 10),
            running: true,
            paused: true,
            actionLabel: 'End session',
            onAction: () {},
            onMenu: () {},
            onResume: () => resumed++,
          ),
        ),
      ),
    );
    expect(find.text('Pause'), findsNothing);
    expect(find.text('End session'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    expect(resumed, 1);
  });
}
