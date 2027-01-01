import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/focus_session.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/browser_bridge.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

const _origin = 'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// Counts how often the whole list is read from its start.
class _CountingList extends ListBase<UsageInterval> {
  _CountingList(this._items);
  final List<UsageInterval> _items;
  int passes = 0;
  @override
  int get length => _items.length;
  @override
  set length(int value) => _items.length = value;
  @override
  UsageInterval operator [](int index) {
    if (index == 0) passes++;
    return _items[index];
  }

  @override
  void operator []=(int index, UsageInterval value) => _items[index] = value;
}

class _Windows extends NativeTracker {
  _Windows(this.source);
  final String Function() source;
  @override
  bool get isWindows => true;
  @override
  Future<bool> setWindowsForegroundWatch(bool enabled) async => true;
  @override
  bool get isAndroid => false;
  @override
  ForegroundApp foreground() =>
      ForegroundApp(source(), 'Browser', processId: 42);
  @override
  Set<String> installedBrowsers() => const {'windows:new-browser.exe'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These controller tests exercise real loopback HTTP, not a widget fake network.
  HttpOverrides.global = null;
  setUpAll(tzdata.initializeTimeZones);
  late LocalStore store;
  late AppController controller;
  late BrowserBridge bridge;
  late HttpClient client;
  late DateTime now;
  late String source;
  String? token;

  Future<(int, Map<String, dynamic>)> request(
    String path, {
    Object? body,
    String? origin = _origin,
    bool authorized = true,
  }) async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      Uri.parse('http://127.0.0.1:${bridge.port}$path'),
    );
    if (origin != null) req.headers.set('Origin', origin);
    if (authorized && token != null) {
      req.headers.set('Authorization', 'Bearer $token');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close().timeout(const Duration(seconds: 5));
    return (
      res.statusCode,
      jsonDecode(await utf8.decoder.bind(res).join()) as Map<String, dynamic>,
    );
  }

  Future<void> pair() async {
    final response = await request(
      '/v1/pair',
      body: {'code': bridge.beginPairing()},
      authorized: false,
    );
    expect(response.$1, 200);
    token = response.$2['token'] as String;
  }

  Future<void> heartbeat({String domain = 'example.com'}) async {
    final response = await request(
      '/v1/heartbeat',
      body: {
        'browser': 'chrome',
        'domain': domain,
        'focused': true,
        'mediaPlaying': false,
      },
    );
    expect(response.$1, 200);
  }

  setUp(() async {
    now = DateTime.utc(2026, 11, 10, 10);
    source = 'windows:chrome.exe';
    token = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          NativeTracker.windowsChannel,
          (_) async => {
            'current': true,
            'idleMs': 0,
            'idleKnown': true,
            'mediaAvailable': true,
            'mediaPlaying': false,
          },
        );
    store = LocalStore.memory();
    await store.saveSetting('tracking_enabled', 'true');
    controller = AppController(
      store: store,
      tracker: _Windows(() => source),
      clock: () => now,
    );
    await controller.initialize(poll: false);
    bridge = BrowserBridge(
      store: store,
      now: () => now,
      trackingEnabled: () => controller.trackingEnabled,
      restrictions: controller.websiteRestrictions,
      askForPass: (host, reason) =>
          controller.requestPass('web:$host', name: host, reason: reason),
    );
    await bridge.start(port: 0);
    controller.browserBridge = bridge;
    client = HttpClient();
  });
  tearDown(() async {
    client.close(force: true);
    await bridge.close();
    controller.dispose();
    await store.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.windowsChannel, null);
  });

  // Source: the approved plan's update notice. Settings warns when a paired
  // extension is older than the app.
  test(
    'an extension older than the app is told apart until it updates',
    () async {
      await pair();
      Future<void> rules(String query) async =>
          expect((await request('/v1/rules$query')).$1, 200);

      await rules('?browser=chrome&version=1.6.31');
      await rules('?browser=edge&version=1.7.0');
      expect(bridge.extensionsOlderThan('1.6.31'), isEmpty);

      await rules('?browser=firefox&version=1.6.9');
      expect(bridge.extensionsOlderThan('1.6.31'), [
        (browser: 'firefox', version: '1.6.9'),
      ]);

      // Updated and reloaded: the old report is forgotten once it goes quiet.
      now = now.add(const Duration(seconds: 76));
      await rules('?browser=firefox&version=1.6.31');
      expect(bridge.extensionsOlderThan('1.6.31'), isEmpty);
    },
  );

  test('an extension that does not say its version counts as older', () async {
    await pair();
    // Extensions up to 1.6.30 ask without a query; an unreadable one must not
    // cost them their rules either.
    for (final query in ['', '?browser=netscape&version=new']) {
      expect((await request('/v1/rules$query')).$1, 200);
    }
    expect(bridge.extensionsOlderThan('1.6.31'), [
      (browser: null, version: null),
    ]);
    await bridge.disconnect();
    expect(bridge.extensionsOlderThan('1.6.31'), isEmpty);
  });

  test('the blocked page asks an AI for a few minutes on that site', () async {
    await pair();
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        schedules: [
          ScheduleWindow(
            weekdays: [1, 2, 3, 4, 5, 6, 7],
            startMinute: 0,
            endMinute: 23 * 60 + 59,
          ),
        ],
      ),
    );
    var rules = (await request('/v1/rules')).$2;
    expect(rules['askAi'], isFalse);
    expect(rules['blocked'], hasLength(1));

    final reasons = <String>[];
    controller.askAi =
        ({
          required what,
          required because,
          required reason,
          required localTime,
          required unlocksToday,
          required source,
          required forPass,
        }) async {
          reasons.add(reason);
          if (reason == 'fail') {
            throw const _Failed('Sign in to use the AI check.');
          }
          return (allow: true, message: 'Okay.', minutes: 20);
        };
    rules = (await request('/v1/rules')).$2;
    expect(rules['askAi'], isTrue);

    // Hosts and a short reason only.
    expect(
      (await request(
        '/v1/pass',
        body: {'domain': 'https://youtube.com/watch', 'reason': 'Lecture'},
      )).$1,
      400,
    );
    expect(
      (await request(
        '/v1/pass',
        body: {'domain': 'youtube.com', 'reason': 'x' * 121},
      )).$1,
      400,
    );
    expect(
      (await request(
        '/v1/pass',
        body: {'domain': 'youtube.com', 'reason': 'Lecture'},
        authorized: false,
      )).$1,
      401,
    );
    // The AI check's own errors reach the page.
    final failed = await request(
      '/v1/pass',
      body: {'domain': 'youtube.com', 'reason': 'fail'},
    );
    expect(failed.$2, {
      'allow': false,
      'message': 'Sign in to use the AI check.',
    });

    final allowed = await request(
      '/v1/pass',
      body: {'domain': 'youtube.com', 'reason': 'Lecture for class'},
    );
    expect(allowed.$2, {'allow': true, 'message': 'Okay.', 'minutes': 20});
    expect(reasons, ['fail', 'Lecture for class']);
    expect((await request('/v1/rules')).$2['blocked'], isEmpty);
    now = now.add(const Duration(minutes: 20));
    expect((await request('/v1/rules')).$2['blocked'], hasLength(1));
  });

  test('the rules answer reads the day once per limit, not once per site', () async {
    controller.trackingEnabled = true;
    ScheduleWindow daily(int start, int end) => ScheduleWindow(
      weekdays: [1, 2, 3, 4, 5, 6, 7],
      startMinute: start,
      endMinute: end,
    );
    final minute = now.hour * 60 + now.minute;
    controller.timezone = 'UTC';
    controller.rules = [
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: [for (var i = 0; i < 20; i++) 'web:video$i.test'],
        dailyMinutes: 1,
      ),
      ActivityRule(
        id: 'social',
        name: 'Social',
        sources: ['web:social.test', 'web:both.test'],
        schedules: [daily((minute + 1430) % 1440, (minute + 30) % 1440)],
      ),
      ActivityRule(
        id: 'late',
        name: 'Late',
        sources: ['web:both.test'],
        schedules: [daily((minute + 1420) % 1440, (minute + 90) % 1440)],
      ),
    ];
    final usage = _CountingList([
      UsageInterval(
        id: 'u',
        deviceId: 'phone',
        source: 'web:video0.test',
        start: now.subtract(const Duration(minutes: 2)),
        end: now,
      ),
    ]);
    controller.usage = usage;

    final blocked = controller.websiteRestrictions()['blocked'] as List;
    expect(blocked, hasLength(22));
    // Once for the daily limit and once for the earned minutes.
    expect(usage.passes, lessThanOrEqualTo(2));
    for (final entry in blocked.cast<Map<String, String>>()) {
      final span = controller.blockSpan('web:${entry['domain']}')!;
      expect(
        (entry['label'], entry['from'], entry['until']),
        (
          span.label,
          span.from?.toIso8601String(),
          span.until.toIso8601String(),
        ),
      );
    }
    String until(String domain) =>
        (blocked.firstWhere((e) => (e as Map)['domain'] == domain)
                as Map)['until']
            as String;
    expect(until('both.test'), isNot(until('social.test')));
  });

  group('AI time on an address that only leads to another site', () {
    Future<void> blockAll(List<String> sources) async {
      await controller.saveRule(
        ActivityRule(
          id: 'all',
          name: 'All',
          sources: sources,
          schedules: [
            ScheduleWindow(
              weekdays: [1, 2, 3, 4, 5, 6, 7],
              startMinute: 0,
              endMinute: 23 * 60 + 59,
            ),
          ],
        ),
      );
      controller.askAi =
          ({
            required what,
            required because,
            required reason,
            required localTime,
            required unlocksToday,
            required source,
            required forPass,
          }) async => (allow: true, message: 'Okay.', minutes: 5);
    }

    Future<List<Object?>> blocked() async => [
      for (final e in (await request('/v1/rules')).$2['blocked'] as List)
        (e as Map)['domain'],
    ];

    for (final (short, site) in const [
      ('youtu.be', 'youtube.com'),
      ('redd.it', 'reddit.com'),
      ('twitter.com', 'x.com'),
      ('threads.net', 'threads.com'),
      ('gmail.com', 'mail.google.com'),
    ]) {
      for (final asked in [short, site]) {
        test('asked on $asked, opens $short and $site', () async {
          await pair();
          await blockAll(['web:$short', 'web:$site', 'web:other.test']);
          final asking = <String>[];
          controller.askAi =
              ({
                required what,
                required because,
                required reason,
                required localTime,
                required unlocksToday,
                required source,
                required forPass,
              }) async {
                asking.add(what);
                return (allow: true, message: 'Okay.', minutes: 5);
              };

          final answer = await request(
            '/v1/pass',
            body: {'domain': asked, 'reason': 'Lecture'},
          );
          expect(answer.$2['allow'], isTrue);
          expect(asking, ['open $asked']);
          expect(await blocked(), ['other.test']);
          expect((await request('/v1/rules')).$2['passes'], [
            {
              'domain': site,
              'until': now.add(const Duration(minutes: 5)).toIso8601String(),
            },
          ]);
          expect((await store.aiPasses()).map((p) => p.source), ['web:$site']);
          expect(controller.restrictionForSource('web:www.$short'), isNull);

          now = now.add(const Duration(minutes: 5));
          expect(
            await blocked(),
            unorderedEquals([short, site, 'other.test']),
          );
        });
      }
    }

    test('a pass for an Android app is stored as asked', () async {
      await blockAll(['android:com.twitter.android', 'web:x.com']);
      await controller.requestPass(
        'android:com.twitter.android',
        name: 'X',
        reason: 'Work',
      );
      expect((await store.aiPasses()).map((p) => p.source), [
        'android:com.twitter.android',
      ]);
      expect(controller.restrictionForSource('web:x.com'), isNotNull);
    });
  });

  group('the toolbar popup', () {
    Future<(int, Map<String, dynamic>)> site(String? domain) =>
        request('/v1/site', body: {'domain': domain});
    Future<(int, Map<String, dynamic>)> limit(
      String domain,
      int minutes, {
      String? rule,
    }) => request(
      '/v1/limit',
      body: {'domain': domain, 'minutes': minutes, 'rule': rule},
    );
    UsageInterval used(String source, int minutes) => UsageInterval(
      id: 'use-$source-$minutes',
      deviceId: 'phone',
      source: source,
      start: now.subtract(Duration(minutes: minutes)),
      end: now,
    );

    setUp(() async {
      await bridge.close();
      bridge = BrowserBridge(
        store: store,
        now: () => now,
        trackingEnabled: () => controller.trackingEnabled,
        restrictions: controller.websiteRestrictions,
        siteStatus: controller.siteStatus,
        limitSite: controller.limitSite,
      );
      await bridge.start(port: 0);
      controller.browserBridge = bridge;
    });

    test('needs pairing, and a web page can never ask', () async {
      expect((await site('youtube.com')).$1, 401);
      expect((await limit('youtube.com', 15)).$1, 401);
      await pair();
      for (final origin in ['https://example.com', 'null', null]) {
        expect(
          (await request(
            '/v1/site',
            body: {'domain': 'youtube.com'},
            origin: origin,
          )).$1,
          403,
        );
        expect(
          (await request(
            '/v1/limit',
            body: {'domain': 'youtube.com', 'minutes': 15},
            origin: origin,
          )).$1,
          403,
        );
      }
      expect(
        (await request('/v1/site?domain=youtube.com')).$1,
        404,
        reason: 'Only POST, so the browser always sends an origin.',
      );
      expect(controller.rules, isEmpty);
    });

    test(
      'takes hosts only, minutes from 1 to 1440 and no other keys',
      () async {
        await pair();
        for (final body in <Map<String, Object?>>[
          {'domain': 'https://youtube.com/watch?v=1'},
          {'domain': 'youtube.com/watch'},
          {'domain': 42},
          {'domain': 'youtube.com', 'title': 'Lecture'},
          {'domain': 'youtube.com', 'url': 'https://youtube.com/'},
        ]) {
          expect(
            (await request('/v1/site', body: body)).$1,
            400,
            reason: '$body',
          );
        }
        for (final body in <Map<String, Object?>>[
          {'domain': 'https://youtube.com/', 'minutes': 15},
          {'domain': 'youtube.com', 'minutes': 0},
          {'domain': 'youtube.com', 'minutes': 1441},
          {'domain': 'youtube.com', 'minutes': 15.5},
          {'domain': 'youtube.com', 'minutes': '15'},
          {'domain': 'youtube.com'},
          {'domain': 'youtube.com', 'minutes': 15, 'rule': 7},
          {'domain': 'youtube.com', 'minutes': 15, 'title': 'Lecture'},
        ]) {
          expect(
            (await request('/v1/limit', body: body)).$1,
            400,
            reason: '$body',
          );
        }
        try {
          final oversized = await request(
            '/v1/limit',
            body: {'domain': 'youtube.com', 'minutes': 'x' * 5000},
          );
          expect(oversized.$1, 400);
        } on HttpException {
          // The server closes before reading it all; Windows reports a reset.
        }
        expect(controller.rules, isEmpty);
        expect((await limit('youtube.com', 1)).$1, 200);
        expect(controller.rules.single.dailyMinutes, 1);
      },
    );

    test('asking about a site is not using it', () async {
      await pair();
      expect((await site('youtube.com')).$2, {
        'enabled': true,
        'site': {'name': 'YouTube'},
      });
      expect((await site(null)).$2, {'enabled': true});
      await controller.refresh();
      await controller.reloadUsage();
      expect(controller.usage, isEmpty);
      expect(bridge.observationFor(source), isNull);
    });

    test('a known service gets the Limit button\'s rule for it', () async {
      await pair();
      final saved = await limit('www.youtube.com', 30);
      expect(saved.$1, 200);
      final rule = controller.rules.single;
      expect(rule.name, 'YouTube');
      expect(rule.sources, {
        'web:youtube.com',
        'web:youtu.be',
        'android:com.google.android.youtube',
      });
      expect(rule.dailyMinutes, 30);
      expect(rule.focusBlock, isTrue);
      expect(rule.schedules, isEmpty);
      expect(rule.gatesEarnedTime, isTrue);
      expect(saved.$2['site'], {
        'name': 'YouTube',
        'limit': {
          'rule': rule.id,
          'name': 'YouTube',
          'minutes': 30,
          'left': 30,
          'own': true,
        },
      });
      // Applies at once, everywhere the rule reaches.
      controller.usage = [used('android:com.google.android.youtube', 30)];
      expect((await site('youtu.be')).$2['site']['limit']['left'], 0);
      final blocked = (await request('/v1/rules')).$2['blocked'] as List;
      expect(
        blocked.map((b) => b['domain']),
        containsAll(['youtube.com', 'youtu.be']),
      );
      // Asking again with no rule id is out of date now.
      expect((await limit('youtube.com', 15)).$1, 409);
    });

    test('an unknown host gets a rule for just that host', () async {
      await pair();
      expect((await site('notes.example.org')).$2['site'], {
        'name': 'notes.example.org',
      });
      expect((await limit('notes.example.org', 15)).$1, 200);
      final rule = controller.rules.single;
      expect(rule.name, 'notes.example.org');
      expect(rule.sources, {'web:notes.example.org'});
      expect(rule.focusBlock, isTrue);
    });

    test('a rule for only this service is changed, keeping the rest', () async {
      await pair();
      final window = ScheduleWindow(
        weekdays: [6, 7],
        startMinute: 8 * 60,
        endMinute: 9 * 60,
      );
      await controller.saveRule(
        ActivityRule(
          id: 'yt',
          name: 'Videos',
          sources: ['web:youtube.com', 'android:com.google.android.youtube'],
          focusBlock: false,
          dailyMinutes: 60,
          schedules: [window],
        ),
      );
      controller.usage = [used('web:youtube.com', 20)];
      expect((await site('youtube.com')).$2['site']['limit'], {
        'rule': 'yt',
        'name': 'Videos',
        'minutes': 60,
        'left': 40,
        'own': true,
      });
      expect((await limit('youtube.com', 15)).$1, 409);
      expect((await limit('youtube.com', 15, rule: 'other')).$1, 409);
      final changed = await limit('youtube.com', 30, rule: 'yt');
      expect(changed.$1, 200);
      expect(changed.$2['site']['limit']['left'], 10);
      final rule = controller.rules.single;
      expect(rule.dailyMinutes, 30);
      expect(rule.name, 'Videos');
      expect(rule.focusBlock, isFalse);
      expect(rule.sources, {
        'web:youtube.com',
        'android:com.google.android.youtube',
      });
      expect(rule.schedules.single.toJson(), window.toJson());
    });

    test('a rule for a wider domain is shared and not changed', () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'ms',
          name: 'Microsoft',
          sources: ['web:microsoft.com'],
          dailyMinutes: 60,
        ),
      );
      await controller.saveRule(
        ActivityRule(
          id: 'ex',
          name: 'Example',
          sources: ['web:example.com'],
          dailyMinutes: 60,
        ),
      );
      expect(
        (await site('teams.microsoft.com')).$2['site']['limit']['own'],
        isFalse,
      );
      expect(
        (await site('blog.example.com')).$2['site']['limit']['own'],
        isFalse,
      );
      expect((await site('example.com')).$2['site']['limit']['own'], isTrue);
      expect(
        (await site('www.example.com')).$2['site']['limit']['own'],
        isTrue,
      );
      expect((await limit('teams.microsoft.com', 15, rule: 'ms')).$1, 409);
      expect((await limit('blog.example.com', 15, rule: 'ex')).$1, 409);
      expect(controller.rules.map((r) => r.dailyMinutes), everyElement(60));
      expect((await limit('www.example.com', 15, rule: 'ex')).$1, 200);
      expect(controller.rules.firstWhere((r) => r.id == 'ex').dailyMinutes, 15);
    });

    test('the YouTube rule is its own on every YouTube host', () async {
      await pair();
      expect((await limit('youtube.com', 30)).$1, 200);
      for (final host in ['youtube.com', 'm.youtube.com', 'youtu.be']) {
        expect(
          (await site(host)).$2['site']['limit']['own'],
          isTrue,
          reason: host,
        );
      }
    });

    test('a limit shared with other apps is named and not changed', () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'social',
          name: 'Social media',
          sources: ['web:youtube.com', 'web:instagram.com'],
          dailyMinutes: 60,
        ),
      );
      await controller.saveRule(
        ActivityRule(
          id: 'yt',
          name: 'YouTube',
          sources: ['web:youtube.com'],
          dailyMinutes: 90,
        ),
      );
      controller.usage = [used('web:instagram.com', 42)];
      // Of several limits, the one with the least time left.
      expect((await site('youtube.com')).$2['site']['limit'], {
        'rule': 'social',
        'name': 'Social media',
        'minutes': 60,
        'left': 18,
        'own': false,
      });
      final refused = await limit('youtube.com', 15, rule: 'social');
      expect(refused.$1, 409);
      expect(refused.$2['error'], isA<String>());
      expect(
        controller.rules.firstWhere((r) => r.id == 'social').dailyMinutes,
        60,
      );
    });

    test('strict mode refuses a longer limit in its own words', () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'yt',
          name: 'YouTube',
          sources: ['web:youtube.com'],
          dailyMinutes: 30,
        ),
      );
      await controller.setStrictMode(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final refused = await limit('youtube.com', 60, rule: 'yt');
      expect(refused.$1, 409);
      expect(refused.$2, {
        'error':
            'Strict mode: you can\'t loosen a rule during your focus session.',
      });
      expect(controller.rules.single.dailyMinutes, 30);
      // Stricter is always fine.
      expect((await limit('youtube.com', 15, rule: 'yt')).$1, 200);
      expect(controller.rules.single.dailyMinutes, 15);
    });

    test('a change behind the unlock pause is left to the app', () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'yt',
          name: 'YouTube',
          sources: ['web:youtube.com'],
          dailyMinutes: 30,
        ),
      );
      await controller.setUnlockPause(30);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      final refused = await limit('youtube.com', 60, rule: 'yt');
      expect(refused.$1, 409);
      expect(refused.$2, {
        'error': 'Change this in Grindset. It asks for a reason first.',
        'unlockPause': true,
      });
      expect(controller.rules.single.dailyMinutes, 30);
    });

    test('tracking off says so and saves nothing', () async {
      await pair();
      await controller.disableTracking();
      expect((await site('youtube.com')).$2, {'enabled': false});
      expect((await limit('youtube.com', 15)).$1, 409);
      expect(controller.rules, isEmpty);
    });

    group('a rule with a weekend limit', () {
      // 19 December 2026 is a Saturday. Jakarta is UTC+7.
      Future<void> weekendRule() async {
        await controller.setTimezone('Asia/Jakarta');
        await controller.saveRule(
          ActivityRule(
            id: 'yt',
            name: 'YouTube',
            sources: ['web:youtube.com'],
            dailyMinutes: 30,
            weekendMinutes: 120,
          ),
        );
        controller.usage = [used('web:youtube.com', 20)];
      }

      test('on a Saturday shows and changes the weekend limit', () async {
        now = DateTime.utc(2026, 12, 19, 10);
        await pair();
        await weekendRule();
        expect((await site('youtube.com')).$2['site']['limit'], {
          'rule': 'yt',
          'name': 'YouTube',
          'minutes': 120,
          'left': 100,
          'own': true,
          'days': 'weekends',
        });
        final changed = await limit('youtube.com', 60, rule: 'yt');
        expect(changed.$1, 200);
        expect(changed.$2['site']['limit'], {
          'rule': 'yt',
          'name': 'YouTube',
          'minutes': 60,
          'left': 40,
          'own': true,
          'days': 'weekends',
        });
        final rule = controller.rules.single;
        expect(rule.dailyMinutes, 30);
        expect(rule.weekendMinutes, 60);
      });

      test('on a weekday shows and changes the weekday limit', () async {
        now = DateTime.utc(2026, 12, 18, 10);
        await pair();
        await weekendRule();
        expect((await site('youtube.com')).$2['site']['limit'], {
          'rule': 'yt',
          'name': 'YouTube',
          'minutes': 30,
          'left': 10,
          'own': true,
          'days': 'weekdays',
        });
        final changed = await limit('youtube.com', 45, rule: 'yt');
        expect(changed.$1, 200);
        expect(changed.$2['site']['limit']['minutes'], 45);
        expect(changed.$2['site']['limit']['left'], 25);
        expect(changed.$2['site']['limit']['days'], 'weekdays');
        final rule = controller.rules.single;
        expect(rule.dailyMinutes, 45);
        expect(rule.weekendMinutes, 120);
      });

      test('Friday 23:30 UTC is already Saturday in Jakarta', () async {
        now = DateTime.utc(2026, 12, 18, 23, 30);
        await pair();
        await weekendRule();
        final shown = (await site('youtube.com')).$2['site']['limit'];
        expect(shown['days'], 'weekends');
        expect(shown['minutes'], 120);
        // Friday's 20 minutes before Jakarta's midnight do not count.
        controller.usage = [
          UsageInterval(
            id: 'friday',
            deviceId: 'phone',
            source: 'web:youtube.com',
            start: DateTime.utc(2026, 12, 18, 16, 30),
            end: DateTime.utc(2026, 12, 18, 16, 50),
          ),
        ];
        expect((await site('youtube.com')).$2['site']['limit']['left'], 120);
      });

      test('the same limit on both is kept as one daily limit', () async {
        now = DateTime.utc(2026, 12, 19, 10);
        await pair();
        await weekendRule();
        final changed = await limit('youtube.com', 30, rule: 'yt');
        expect(changed.$1, 200);
        expect(changed.$2['site']['limit'], isNot(contains('days')));
        final rule = controller.rules.single;
        expect(rule.dailyMinutes, 30);
        expect(rule.weekendMinutes, isNull);
        expect(rule.toJson(), isNot(contains('weekend_minutes')));
      });

      test('without one, no days are named on any day', () async {
        now = DateTime.utc(2026, 12, 19, 10);
        await pair();
        await controller.setTimezone('Asia/Jakarta');
        expect((await limit('youtube.com', 30)).$1, 200);
        final shown = (await site('youtube.com')).$2['site']['limit'];
        expect(shown, isNot(contains('days')));
        expect(shown['minutes'], 30);
        expect(controller.rules.single.weekendMinutes, isNull);
      });
    });

    test('the earned minutes and when the next one comes', () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'yt',
          name: 'YouTube',
          sources: ['web:youtube.com'],
          dailyMinutes: 60,
        ),
      );
      controller.history = [
        FocusSession(
          id: 'morning',
          phase: SessionPhase.focus,
          start: now.subtract(const Duration(minutes: 22)),
          end: now,
        ),
      ];
      final balance = controller.earnedBalance!;
      expect((await site(null)).$2['earned'], {
        'left': balance.left,
        'nextIn': balance.nextIn,
      });
    });
  });

  test(
    'an app without the popup requests answers that it does not know them',
    () async {
      await pair();
      expect(
        (await request('/v1/site', body: {'domain': 'youtube.com'})).$1,
        404,
      );
      expect(
        (await request(
          '/v1/limit',
          body: {'domain': 'youtube.com', 'minutes': 15},
        )).$1,
        404,
      );
    },
  );

  test('health records only authenticated successful policy requests and resets on disconnect', () async {
    expect(bridge.isListening, isTrue);
    expect(bridge.lastPolicyRequestAt, isNull);
    await request('/v1/rules', authorized: false);
    expect(bridge.lastPolicyRequestAt, isNull);
    await pair();
    await request('/v1/rules');
    expect(bridge.lastPolicyRequestAt, now);
    await bridge.disconnect();
    expect(bridge.lastPolicyRequestAt, isNull);
  });

  test('a Firefox-based browser pairs, and its heartbeat counts while Zen is in front', () async {
    const firefox = 'moz-extension://0f1e2d3c-4b5a-4697-8877-665544332211';
    final paired = await request(
      '/v1/pair',
      body: {'code': bridge.beginPairing()},
      origin: firefox,
      authorized: false,
    );
    expect(paired.$1, 200);
    token = paired.$2['token'] as String;
    expect(
      (await request(
        '/v1/heartbeat',
        origin: firefox,
        body: {
          'browser': 'firefox',
          'domain': 'example.com',
          'focused': true,
          'mediaPlaying': false,
        },
      )).$1,
      200,
    );
    expect(bridge.observationFor('windows:zen.exe')?.source, 'web:example.com');
    expect(
      bridge.observationFor('windows:firefox.exe')?.source,
      'web:example.com',
    );
    // Another browser in front does not borrow the Firefox heartbeat.
    expect(bridge.observationFor('windows:chrome.exe'), isNull);
    // A look-alike origin is still refused.
    expect(
      (await request('/v1/rules', origin: 'moz-extension://not-a-uuid')).$1,
      403,
    );
  });

  // Source: "there should be like something showing how much earned minutes
  // already"; the captain chose the browser's toolbar icon among its places.
  test('the extension is sent the balance only while a rule blocks', () async {
    await pair();
    await controller.saveRule(
      ActivityRule(
        id: 'watch',
        name: 'Watch',
        sources: ['web:tracked.test'],
        focusBlock: false,
      ),
    );
    expect((await request('/v1/rules')).$2.containsKey('earnedLeft'), isFalse);
    await controller.saveRule(
      ActivityRule(
        id: 'video',
        name: 'Video',
        sources: ['web:youtube.com'],
        focusBlock: false,
        dailyMinutes: 60,
      ),
    );
    controller.history = [
      FocusSession(
        id: 'morning',
        phase: SessionPhase.focus,
        start: now.subtract(const Duration(hours: 2)),
        end: now.subtract(const Duration(hours: 1)),
      ),
    ];
    expect((await request('/v1/rules')).$2['earnedLeft'], 12);
  });

  test('pairing requires an extension origin, a live code and an authenticated token', () async {
    final code = bridge.beginPairing();
    expect(
      (await request(
        '/v1/pair',
        body: {'code': code},
        origin: 'https://example.com',
      )).$1,
      403,
    );
    expect((await request('/v1/rules')).$1, 401);
    for (var i = 0; i < 5; i++) {
      expect((await request('/v1/pair', body: {'code': 'not-a-code'})).$1, 403);
    }
    expect((await request('/v1/pair', body: {'code': code})).$1, 403);
    await pair();
    expect((await request('/v1/rules')).$2['enabled'], isTrue);
    await bridge.disconnect();
    expect((await request('/v1/rules')).$1, 401);
  });

  test('a browser paired before per-origin tokens keeps the legacy token after another origin pairs', () async {
    const edge = 'chrome-extension://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final legacy = await store.setting('browser_pair_token');
    expect(legacy, isNotNull);
    token = legacy;
    expect((await request('/v1/rules')).$1, 200);

    final paired = await request(
      '/v1/pair',
      body: {'code': bridge.beginPairing()},
      origin: edge,
      authorized: false,
    );
    expect(paired.$1, 200);
    final bound = paired.$2['token'] as String;

    token = legacy;
    expect((await request('/v1/rules')).$1, 200);
    expect(
      (await request(
        '/v1/heartbeat',
        body: {
          'browser': 'chrome',
          'domain': 'example.com',
          'focused': true,
          'mediaPlaying': false,
        },
      )).$1,
      200,
    );
    expect((await request('/v1/rules', origin: edge)).$1, 401);

    token = bound;
    expect((await request('/v1/rules', origin: edge)).$1, 200);
    expect((await request('/v1/rules')).$1, 401);

    await bridge.disconnect();
    token = legacy;
    expect((await request('/v1/rules')).$1, 401);
    token = bound;
    expect((await request('/v1/rules', origin: edge)).$1, 401);
  });

  group('browsers that share one extension folder', () {
    Future<int> get(String bearer, {String? origin = _origin}) async {
      token = bearer;
      return (await request('/v1/rules', origin: origin)).$1;
    }

    Future<int> post(String bearer) async {
      token = bearer;
      return (await request(
        '/v1/heartbeat',
        body: {
          'browser': 'chrome',
          'domain': 'example.com',
          'focused': true,
          'mediaPlaying': false,
        },
      )).$1;
    }

    Future<String> pairOne() async {
      await pair();
      return token!;
    }

    Future<void> restart() async {
      await bridge.close();
      bridge = BrowserBridge(
        store: store,
        now: () => now,
        trackingEnabled: () => controller.trackingEnabled,
        restrictions: controller.websiteRestrictions,
      );
      await bridge.start(port: 0);
      controller.browserBridge = bridge;
    }

    test('stay paired together, also after a restart', () async {
      final chrome = await pairOne();
      final edge = await pairOne();
      expect(chrome, isNot(edge));
      Future<void> works() async {
        for (final paired in [chrome, edge]) {
          expect(await get(paired), 200);
          expect(await get(paired, origin: null), 200);
          expect(await post(paired), 200);
        }
        expect(await get('not-a-token'), 401);
        expect(await get('not-a-token', origin: null), 401);
      }

      await works();
      await restart();
      await works();

      await bridge.disconnect();
      for (final paired in [chrome, edge]) {
        expect(await get(paired), 401);
        expect(await get(paired, origin: null), 401);
        expect(await post(paired), 401);
      }
      await restart();
      expect(await get(chrome), 401);
      expect(await get(edge), 401);
    });

    test('keep the 10 newest pairings', () async {
      final tokens = [for (var i = 0; i < 12; i++) await pairOne()];
      Future<void> newestTen() async {
        for (final (index, paired) in tokens.indexed) {
          expect(await get(paired), index < 2 ? 401 : 200, reason: '$index');
        }
      }

      await newestTen();
      await restart();
      await newestTen();
      final saved =
          jsonDecode((await store.setting('browser_pair_tokens'))!) as Map;
      expect(saved[_origin], hasLength(10));
    });

    test('that paired in 1.14.0 stay paired beside a new one', () async {
      await store.saveSetting(
        'browser_pair_tokens',
        jsonEncode({_origin: 'saved-by-1.14.0'}),
      );
      await restart();
      expect(await get('saved-by-1.14.0'), 200);
      final edge = await pairOne();
      expect(await get(edge), 200);
      expect(await get('saved-by-1.14.0'), 200);
      await restart();
      expect(await get('saved-by-1.14.0'), 200);
      expect(await get(edge), 200);
      // An origin with tokens of its own no longer takes the oldest kind.
      final legacy = (await store.setting('browser_pair_token'))!;
      expect(await get(legacy), 401);
    });

    test('ignore saved tokens that cannot be read', () async {
      const other = 'chrome-extension://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      await store.saveSetting(
        'browser_pair_tokens',
        jsonEncode({
          _origin: [7, 'good', null],
          other: [],
          'https://example.com': ['bad'],
        }),
      );
      await restart();
      expect(await get('good'), 200);
      expect(await get('bad', origin: null), 401);
      final legacy = (await store.setting('browser_pair_token'))!;
      expect(await get(legacy, origin: other), 200);
    });
  });

  test('a focused browser window vouches for its extension on pages without a web domain, a background window does not', () async {
    await pair();
    Future<int> beat(Map<String, Object?> body) async => (await request(
      '/v1/heartbeat',
      body: {'browser': 'chrome', 'mediaPlaying': false, ...body},
    )).$1;

    expect(
      await beat({'domain': null, 'focused': false, 'windowFocused': true}),
      200,
    );
    expect(bridge.lastHeartbeat(source), now);
    expect(bridge.observationFor(source), isNull);

    final heard = now;
    now = now.add(const Duration(seconds: 5));
    expect(
      await beat({'domain': null, 'focused': false, 'windowFocused': false}),
      200,
    );
    expect(bridge.lastHeartbeat(source), heard);

    now = now.add(const Duration(seconds: 5));
    expect(await beat({'domain': null, 'focused': false}), 200);
    expect(bridge.lastHeartbeat(source), heard);
    expect(await beat({'domain': 'example.com', 'focused': true}), 200);
    expect(bridge.lastHeartbeat(source), now);

    expect(
      await beat({'domain': null, 'focused': false, 'windowFocused': 'yes'}),
      400,
    );
    expect(
      await beat({'domain': null, 'focused': false, 'windowFocused': null}),
      400,
    );
  });

  test('Vivaldi is not a browser the extension can vouch for', () async {
    expect(BrowserBridge.supports('windows:vivaldi.exe'), isFalse);
    await pair();
    expect(
      (await request(
        '/v1/heartbeat',
        body: {
          'browser': 'vivaldi',
          'domain': null,
          'focused': false,
          'mediaPlaying': false,
        },
      )).$1,
      400,
    );
  });

  test(
    'Chrome privileged GET can omit Origin, but still requires its token',
    () async {
      await pair();
      expect((await request('/v1/rules', origin: null)).$1, 200);
      expect(
        (await request('/v1/rules', origin: null, authorized: false)).$1,
        401,
      );
      expect(
        (await request('/v1/rules', origin: 'https://example.com')).$1,
        403,
      );
      expect(
        (await request(
          '/v1/pair',
          origin: null,
          body: {'code': bridge.beginPairing()},
        )).$1,
        403,
      );
      expect((await request('/v1/unknown', origin: null)).$1, 403);
    },
  );

  test(
    'the wire format rejects complete URLs and extra page metadata',
    () async {
      await pair();
      expect(
        (await request(
          '/v1/heartbeat',
          body: {
            'browser': 'chrome',
            'domain': 'https://example.com/private?q=secret',
            'focused': true,
            'mediaPlaying': false,
          },
        )).$1,
        400,
      );
      expect(
        (await request(
          '/v1/heartbeat',
          body: {
            'browser': 'chrome',
            'domain': 'example.com',
            'focused': true,
            'mediaPlaying': false,
            'title': 'Never collect',
          },
        )).$1,
        400,
      );
      expect(bridge.observationFor(source), isNull);
      await heartbeat(domain: 'www.EXAMPLE.com');
      expect(bridge.observationFor(source)?.source, 'web:example.com');
      now = now.add(const Duration(seconds: 13));
      expect(bridge.observationFor(source), isNull);
    },
  );

  test('website intervals stop at confirmed browser heartbeats, never a disconnected estimate', () async {
    await pair();
    await heartbeat();
    await controller.refresh();
    now = now.add(const Duration(seconds: 5));
    await heartbeat();
    await controller.refresh();
    await controller.reloadUsage();
    expect(
      combinedUsage(
        controller.usage.where((i) => i.source == 'web:example.com'),
      ),
      const Duration(seconds: 5),
    );
    expect(
      controller.deviceUsage(controller.deviceId),
      const Duration(seconds: 5),
      reason: 'Browser app and domain intervals must not double count.',
    );
    now = now.add(const Duration(seconds: 13));
    await controller.refresh();
    await controller.reloadUsage();
    expect(
      combinedUsage(
        controller.usage.where((i) => i.source == 'web:example.com'),
      ),
      const Duration(seconds: 5),
    );
  });

  test('waking from sleep on the same site does not count the sleep', () async {
    await pair();
    await heartbeat();
    await controller.refresh();
    now = now.add(const Duration(seconds: 5));
    await heartbeat();
    await controller.refresh();
    now = now.add(const Duration(hours: 2));
    await heartbeat();
    await controller.refresh();
    now = now.add(const Duration(seconds: 5));
    await heartbeat();
    await controller.refresh();
    await controller.reloadUsage();
    expect(
      combinedUsage(
        controller.usage.where((i) => i.source == 'web:example.com'),
      ),
      const Duration(seconds: 10),
    );
    expect(
      controller.deviceUsage(controller.deviceId),
      const Duration(seconds: 10),
    );
  });

  test('a browser heartbeat cannot attribute website use while another app is foreground', () async {
    await pair();
    source = 'windows:notepad.exe';
    await heartbeat();
    await controller.refresh();
    now = now.add(const Duration(seconds: 5));
    await heartbeat();
    await controller.refresh();
    await controller.reloadUsage();
    expect(controller.usage.where((i) => i.source.startsWith('web:')), isEmpty);
  });

  test(
    'resuming tracking cannot backdate website usage into the disabled gap',
    () async {
      await pair();
      await heartbeat();
      await controller.refresh();
      now = now.add(const Duration(seconds: 5));
      await heartbeat();
      await controller.refresh();
      await controller.disableTracking();
      now = now.add(const Duration(seconds: 3));
      await controller.enableTracking();
      now = now.add(const Duration(seconds: 2));
      await heartbeat();
      await controller.refresh();
      await controller.reloadUsage();
      expect(
        combinedUsage(
          controller.usage.where((i) => i.source.startsWith('web:')),
        ),
        const Duration(seconds: 7),
      );
    },
  );

  test(
    'subdomain budgets share the policy, and there is no way to lift a block',
    () async {
      await pair();
      await controller.saveRule(
        ActivityRule(
          id: 'site',
          name: 'Site',
          dailyMinutes: 1,
          sources: ['web:example.com'],
        ),
      );
      await controller.saveRule(
        ActivityRule(
          id: 'other',
          name: 'Other',
          dailyMinutes: 1,
          sources: ['web:another.com'],
        ),
      );
      for (final (id, host) in [
        ('first', 'm.example.com'),
        ('second', 'another.com'),
      ]) {
        await store.putUsage(
          UsageInterval(
            id: id,
            deviceId: controller.deviceId,
            source: 'web:$host',
            start: now.subtract(const Duration(minutes: 1)),
            end: now,
          ),
        );
      }
      await controller.reloadUsage();
      expect(
        controller.restrictionForSource('web:sub.example.com'),
        'Daily budget reached',
      );
      // The old temporary-override route is gone.
      expect(
        (await request('/v1/override', body: {'domain': 'example.com'})).$1,
        404,
      );
      expect(
        controller.restrictionForSource('web:sub.example.com'),
        'Daily budget reached',
      );
      expect(
        controller.restrictionForSource('web:another.com'),
        'Daily budget reached',
      );
      expect(
        matchesSource('web:example.com', 'web:example.com.evil.test'),
        isFalse,
      );
    },
  );

  test(
    'in strict mode, a browser in front without the extension is blocked',
    () async {
      await controller.saveRule(
        ActivityRule(id: 'video', name: 'Video', sources: ['web:video.test']),
      );
      await controller.setStrictMode(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.refresh();
      // A moment's grace while the extension wakes up.
      expect(controller.restrictionForSource(source), isNull);
      now = now.add(const Duration(seconds: 11));
      await controller.refresh();
      expect(
        controller.restrictionForSource(source),
        contains('turn on the Grindset extension'),
      );
      await pair();
      await heartbeat();
      expect(controller.restrictionForSource(source), isNull);
      // Brave is supported by the extension too, so it asks to turn it on.
      source = 'windows:brave.exe';
      await controller.refresh();
      now = now.add(const Duration(seconds: 11));
      expect(
        controller.restrictionForSource(source),
        contains('turn on the Grindset extension'),
      );
      // The extension can't run in these. The last one only Windows knows.
      for (final browser in ['vivaldi', 'arc', 'comet', 'new-browser']) {
        source = 'windows:$browser.exe';
        await controller.refresh();
        now = now.add(const Duration(seconds: 11));
        await controller.refresh();
        expect(
          controller.restrictionForSource(source),
          contains('Use Chrome, Edge, Firefox or Zen'),
        );
      }
      source = 'windows:discord.exe';
      await controller.refresh();
      now = now.add(const Duration(seconds: 11));
      await controller.refresh();
      expect(controller.restrictionForSource(source), isNull);
      source = 'windows:brave.exe';
      // Once the session is over, browsers are left alone again.
      now = now.add(const Duration(minutes: 30));
      expect(controller.restrictionForSource(source), isNull);
    },
  );

  test(
    'in strict mode with no earned time left, a browser without the extension '
    'is blocked',
    () async {
      await controller.saveRule(
        ActivityRule(id: 'video', name: 'Video', sources: ['web:video.test']),
      );
      await controller.setStrictMode(true);
      expect(controller.strictLock, isNull);
      expect(controller.outOfEarnedTime, isTrue);
      await controller.refresh();
      expect(controller.restrictionForSource(source), isNull);
      now = now.add(const Duration(seconds: 11));
      await controller.refresh();
      expect(
        controller.restrictionForSource(source),
        'Strict mode: turn on the Grindset extension in this browser to use it '
        'while no earned time is left.',
      );
      controller.strictMode = false;
      expect(controller.restrictionForSource(source), isNull);
    },
  );

  test(
    'in strict mode, a new tab does not block a browser whose sites it can read',
    () async {
      Object? bar = 'docs.test';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            NativeTracker.windowsChannel,
            (_) async => {
              'current': true,
              'idleMs': 0,
              'idleKnown': true,
              'mediaAvailable': true,
              'mediaPlaying': false,
              'host': bar,
            },
          );
      await controller.saveRule(
        ActivityRule(id: 'video', name: 'Video', sources: ['web:video.test']),
      );
      await controller.setStrictMode(true);
      await controller.startSession(
        const Duration(minutes: 25),
        SessionPhase.focus,
      );
      await controller.refresh();
      now = now.add(const Duration(seconds: 11));
      await controller.refresh();
      expect(controller.restrictionForSource(source), isNull);
      // The address bar is empty: a new tab.
      bar = '';
      await controller.refresh();
      expect(controller.restrictionForSource(source), isNull);
      // It can't be read at all.
      bar = null;
      await controller.refresh();
      expect(
        controller.restrictionForSource(source),
        contains('turn on the Grindset extension'),
      );
    },
  );

  test('an unfocused heartbeat from a different extension origin does not erase another browser observation', () async {
    source = 'windows:firefox.exe';
    const firefoxOrigin =
        'moz-extension://11111111-1111-4111-8111-111111111111';
    const zenOrigin = 'moz-extension://22222222-2222-4222-8222-222222222222';
    final firefoxPair = await request(
      '/v1/pair',
      origin: firefoxOrigin,
      body: {'code': bridge.beginPairing()},
      authorized: false,
    );
    expect(firefoxPair.$1, 200);
    final firefoxToken = firefoxPair.$2['token'] as String;
    final zenPair = await request(
      '/v1/pair',
      origin: zenOrigin,
      body: {'code': bridge.beginPairing()},
      authorized: false,
    );
    expect(zenPair.$1, 200);
    final zenToken = zenPair.$2['token'] as String;
    expect(firefoxToken, isNot(zenToken));

    token = firefoxToken;
    final focused = await request(
      '/v1/heartbeat',
      origin: firefoxOrigin,
      body: {
        'browser': 'firefox',
        'domain': 'example.com',
        'focused': true,
        'mediaPlaying': false,
      },
    );
    expect(focused.$1, 200);
    expect(bridge.observationFor(source)?.source, 'web:example.com');

    // A token issued for Firefox is rejected for Zen's origin.
    final wrongOrigin = await request(
      '/v1/heartbeat',
      origin: zenOrigin,
      body: {
        'browser': 'firefox',
        'domain': 'other.test',
        'focused': false,
        'mediaPlaying': false,
      },
    );
    expect(wrongOrigin.$1, 401);

    token = zenToken;
    final otherBlur = await request(
      '/v1/heartbeat',
      origin: zenOrigin,
      body: {
        'browser': 'firefox',
        'domain': 'other.test',
        'focused': false,
        'mediaPlaying': false,
      },
    );
    expect(otherBlur.$1, 200);
    expect(bridge.observationFor(source)?.source, 'web:example.com');
  });

  test('Windows native audio playback keeps tracking active even when browser extension reports no media', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          NativeTracker.windowsChannel,
          (_) async => {
            'current': true,
            'idleMs': 240000,
            'idleKnown': true,
            'mediaAvailable': true,
            'mediaPlaying': true,
          },
        );
    await pair();
    await heartbeat(domain: 'video.test');
    await controller.refresh();
    now = now.add(const Duration(seconds: 5));
    await heartbeat(domain: 'video.test');
    await controller.refresh();
    await controller.reloadUsage();
    expect(
      combinedUsage(
        controller.usage.where((i) => i.source == 'web:video.test'),
      ),
      const Duration(seconds: 5),
    );
  });
}

class _Failed implements Exception {
  const _Failed(this.message);
  final String message;
  @override
  String toString() => message;
}
