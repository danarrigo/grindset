import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);

  late LocalStore store;
  late AppController c;

  setUp(() {
    store = LocalStore.memory();
    c = AppController(
      store: store,
      tracker: NativeTracker(),
      clock: () => DateTime.utc(2026, 11, 10, 10),
    );
  });
  tearDown(() async {
    c.dispose();
    await store.close();
  });

  test(
    'an unknown saved timezone falls back to the device zone with a notice',
    () async {
      await store.saveSetting('timezone', 'Mars/Olympus');
      await c.initialize(initialTimezone: 'Asia/Tokyo', poll: false);

      expect(c.timezone, 'Asia/Tokyo');
      expect(await store.setting('timezone'), 'Asia/Tokyo');
      expect(c.startupNotices.single, contains('Mars/Olympus'));
    },
  );

  test('an unknown saved timezone and device zone fall back to UTC', () async {
    await store.saveSetting('timezone', 'Mars/Olympus');
    await c.initialize(initialTimezone: 'Also/Unknown', poll: false);

    expect(c.timezone, 'UTC');
    expect(c.startupNotices, hasLength(1));
  });

  test('a known saved timezone starts with no notice', () async {
    await store.saveSetting('timezone', 'America/New_York');
    await c.initialize(initialTimezone: 'Asia/Tokyo', poll: false);

    expect(c.timezone, 'America/New_York');
    expect(c.startupNotices, isEmpty);
  });

  test(
    'unreadable saved focus data is left out and reported, not fatal',
    () async {
      await store.saveSetting('focus_profiles', '{not json');
      await store.saveSetting('active_session', '[]');
      await store.saveSetting('paused_focus', 'null');
      await store.saveSetting('budget_warning_rules', '{"a":1}');
      await store.customStatement(
        "INSERT INTO sessions(id,value) VALUES('bad','nonsense')",
      );
      await c.initialize(poll: false);

      expect(c.focusProfiles, isEmpty);
      expect(c.session, isNull);
      expect(c.pausedFocus, isNull);
      expect(c.history, isEmpty);
      expect(
        c.startupNotices,
        containsAll([
          contains('Focus profiles'),
          contains('running focus session'),
          contains('paused focus session'),
          contains('1 saved focus sessions'),
        ]),
      );
    },
  );
}
