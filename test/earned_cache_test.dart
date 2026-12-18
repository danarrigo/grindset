import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _CountingUsage extends ListBase<UsageInterval> {
  int reads = 0;

  @override
  int get length => 0;
  @override
  set length(int value) {}
  @override
  UsageInterval operator [](int index) => throw RangeError.index(index, this);
  @override
  void operator []=(int index, UsageInterval value) {}
  @override
  Iterator<UsageInterval> get iterator {
    reads++;
    return const <UsageInterval>[].iterator;
  }
}

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test(
    'earned minutes are worked out once a second, not on every read',
    () async {
      var elapsed = Duration.zero;
      final store = LocalStore.memory();
      final c = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => DateTime.utc(2026, 11, 10, 10).add(elapsed),
      );
      addTearDown(() async {
        c.dispose();
        await store.close();
      });
      await c.initialize(poll: false);
      await c.saveRule(
        ActivityRule(
          id: 'video',
          name: 'Video',
          sources: ['web:youtube.com'],
          focusBlock: false,
          dailyMinutes: 60,
        ),
      );
      final usage = _CountingUsage();
      c.usage = usage;

      c.earnedLeft;
      final first = usage.reads;
      expect(first, greaterThan(0));

      for (var i = 0; i < 20; i++) {
        elapsed += const Duration(milliseconds: 1);
        c.earnedLeft;
      }
      expect(usage.reads, first);

      elapsed = const Duration(seconds: 1);
      c.earnedLeft;
      expect(usage.reads, greaterThan(first));
    },
  );
}
