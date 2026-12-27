import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/rule_presets.dart';
import 'package:grindset/core/service_catalog.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  test('every service has a unique name and valid identifiers', () {
    final names = <String>{};
    final owners = <String, String>{};
    for (final service in catalogServices) {
      expect(names.add(service.name), isTrue, reason: service.name);
      expect(service.sources, isNotEmpty, reason: service.name);
      for (final source in service.sources) {
        if (source.startsWith('web:')) {
          expect(websiteHost(source.substring(4)), source.substring(4));
        } else if (source.startsWith('windows:')) {
          expect(
            source,
            matches(RegExp(r'^windows:[a-z0-9 ._!+-]+\.exe$')),
            reason: 'lowercase executable',
          );
        } else {
          expect(source, matches(RegExp(r'^android:[A-Za-z0-9_.]+$')));
        }
        // One identifier belongs to one service, so names never flicker.
        expect(
          owners.putIfAbsent(source, () => service.name),
          service.name,
          reason: source,
        );
      }
    }
    expect(catalogServices.length, greaterThanOrEqualTo(140));
  });

  test('starter presets keep their exact identifiers', () {
    for (final preset in individualRulePresets) {
      expect(serviceNamed(preset.name)!.sources, preset.sources);
    }
  });

  test('families only name catalog services and never whole browsers', () {
    for (final family in catalogFamilies) {
      for (final service in family.services) {
        expect(service.category, isNot('Whole browser'), reason: service.name);
      }
    }
  });

  test('search finds services by name, nickname and website', () {
    expect(searchCatalog('google').first, isA<CatalogFamily>());
    expect((searchCatalog('google').first as CatalogFamily).name, 'Google');
    expect((searchCatalog('ig').first as CatalogService).name, 'Instagram');
    expect((searchCatalog('twitter').first as CatalogService).name, 'X');
    expect((searchCatalog('gmail').first as CatalogService).name, 'Gmail');
    expect((searchCatalog('YouTube').first as CatalogService).name, 'YouTube');
    expect(
      searchCatalog('netfl').whereType<CatalogService>().map((s) => s.name),
      contains('Netflix'),
    );
    expect(searchCatalog(''), isEmpty);
    expect(searchCatalog('zzzz-nothing'), isEmpty);
  });

  test('sources are named after their service', () {
    expect(sourceName('web:m.youtube.com'), 'YouTube');
    expect(sourceName('web:music.youtube.com'), 'YouTube Music');
    expect(sourceName('windows:Spotify.EXE'), 'Spotify');
    expect(sourceName('android:com.netflix.mediaclient'), 'Netflix');
    expect(sourceName('web:example.com'), 'example.com');
  });

  test('game services resolve to their own logos', () {
    expect(logoHost('android:com.supercell.clashroyale'), 'clashroyale.com');
    expect(logoHost('android:com.supercell.brawlstars'), 'brawlstars.com');
    expect(logoHost('android:com.king.candycrushsaga'), 'king.com');
    expect(logoHost('android:com.nianticlabs.pokemongo'), 'pokemongolive.com');
    expect(logoHost('windows:cod.exe'), 'callofduty.com');
    expect(logoHost('windows:among us.exe'), 'innersloth.com');
    expect(logoHost('android:com.kiloo.subwaysurf'), 'subwaysurfers.com');
    expect(logoHost('windows:dota2.exe'), 'dota2.com');
    expect(logoHost('windows:cs2.exe'), 'counter-strike.net');
  });

  for (final (name, app, helper) in const [
    ('Steam', 'windows:steam.exe', 'windows:steamwebhelper.exe'),
    ('Xbox', 'windows:xboxpcapp.exe', 'windows:xboxpcappce.exe'),
    (
      'Riot Client',
      'windows:riotclientservices.exe',
      'windows:riot client.exe',
    ),
    (
      'League of Legends',
      'windows:leagueclient.exe',
      'windows:leagueclientux.exe',
    ),
    ('Minecraft', 'windows:minecraftlauncher.exe', 'windows:minecraft.exe'),
  ]) {
    test('$name covers the process that draws its window', () {
      expect(serviceNamed(name)!.sources, containsAll([app, helper]));
      expect(sourceName(helper), name);
      expect(matchesSource(app, helper), isTrue);
      expect(
        matchesSource(app.toUpperCase().replaceFirst('WINDOWS', 'windows'), helper),
        isTrue,
      );
      expect(matchesSource(helper, app), isFalse);
    });

    test('a saved $name rule blocks and counts that process', () async {
      final now = DateTime.utc(2026, 11, 10, 10);
      final store = LocalStore.memory();
      final controller = AppController(
        store: store,
        tracker: NativeTracker(),
        clock: () => now,
      );
      addTearDown(() async {
        controller.dispose();
        await store.close();
      });
      await controller.initialize(poll: false);
      final rule = ActivityRule(
        id: 'saved',
        name: 'Saved',
        sources: [app],
        focusBlock: false,
        dailyMinutes: 30,
        earnedBlock: false,
      );
      await controller.saveRule(rule);
      expect(controller.restrictionForSource(helper), isNull);
      await store.putUsage(
        UsageInterval(
          id: 'helper',
          deviceId: controller.deviceId,
          source: helper,
          start: DateTime.utc(2026, 11, 10, 9),
          end: DateTime.utc(2026, 11, 10, 9, 30),
        ),
      );
      await controller.reloadUsage();
      expect(controller.ruleUsage(rule), const Duration(minutes: 30));
      expect(controller.restrictionForSource(helper), 'Daily budget reached');
      expect(controller.rules.single.sources, {app});
    });
  }

  test('rules cover the address and app a service moved to', () {
    for (final (name, old, moved) in const [
      ('Copilot', 'web:copilot.microsoft.com', 'web:copilot.com'),
      ('Microsoft 365', 'web:office.com', 'web:m365.cloud.microsoft'),
      (
        'Copilot',
        'android:com.microsoft.copilot',
        'android:com.microsoft.office.officehubrow',
      ),
    ]) {
      expect(serviceNamed(name)!.sources, containsAll([old, moved]));
      expect(sourceName(moved), name);
      expect(matchesSource(old, moved), isTrue);
      expect(matchesSource(moved, old), isFalse);
      expect(namesSource({old}, moved), isTrue);
    }
    expect(
      matchesSource('web:copilot.microsoft.com', 'web:www.copilot.com'),
      isTrue,
    );
    expect(matchesSource('web:microsoft.com', 'web:copilot.com'), isFalse);
    expect(passTarget('web:chat.openai.com'), 'web:chatgpt.com');
    expect(passTarget('web:www.max.com'), 'web:hbomax.com');
    expect(passTarget('web:copilot.microsoft.com'), 'web:copilot.com');
    expect(passTarget('web:office.com'), 'web:m365.cloud.microsoft');
  });

  test('a rule for javaw.exe still covers Minecraft, not the other way', () {
    expect(matchesSource('windows:javaw.exe', 'windows:minecraft.exe'), isTrue);
    expect(matchesSource('windows:minecraft.exe', 'windows:javaw.exe'), isFalse);
    expect(
      serviceNamed('Minecraft')!.sources.any(
        (s) => matchesSource(s, 'windows:javaw.exe'),
      ),
      isFalse,
    );
    expect(primarySource('windows:minecraft.exe'), 'windows:minecraftlauncher.exe');
  });

  test('Skype is no longer offered, but old rules still name it', () {
    expect(searchCatalog('skype'), isEmpty);
    for (final preset in categoryPresets) {
      expect(preset.sources, isNot(contains('windows:skype.exe')));
    }
    for (final family in catalogFamilies) {
      expect(family.sources, isNot(contains('windows:skype.exe')));
    }
    expect(sourceName('windows:skype.exe'), 'Skype');
    expect(sourceName('android:com.skype.raider'), 'Skype');
  });

  test('Vivaldi, Arc and Comet are whole browsers', () {
    for (final browser in ['vivaldi', 'arc', 'comet']) {
      final service = serviceFor('windows:$browser.exe');
      expect(service?.category, 'Whole browser', reason: browser);
      expect(
        searchCatalog(browser).whereType<CatalogService>(),
        contains(service),
      );
    }
  });

  test('Meet, Calendar and Classroom are their own services', () {
    for (final (name, host, app) in const [
      ('Google Meet', 'meet.google.com', 'com.google.android.apps.tachyon'),
      (
        'Google Calendar',
        'calendar.google.com',
        'com.google.android.calendar',
      ),
      (
        'Google Classroom',
        'classroom.google.com',
        'com.google.android.apps.classroom',
      ),
    ]) {
      expect(sourceName('web:$host'), name);
      expect(sourceName('web:www.$host'), name);
      expect(sourceName('android:$app'), name);
      expect(serviceNamed(name)!.category, 'Work and school');
      for (final family in catalogFamilies) {
        expect(family.members, isNot(contains(name)));
      }
    }
  });

  test('unknown Google subdomains keep their own address', () {
    for (final host in ['scholar.google.com', 'accounts.google.com']) {
      expect(sourceName('web:$host'), host);
      expect(serviceFor('web:$host'), isNull);
    }
    expect(sourceName('web:google.com'), 'Google Search');
    expect(sourceName('web:www.google.com'), 'Google Search');
    expect(sourceName('web:m.youtube.com'), 'YouTube');
    expect(sourceName('web:old.reddit.com'), 'Reddit');
    expect(matchesSource('web:google.com', 'web:scholar.google.com'), isTrue);
    expect(matchesSource('web:google.com', 'web:meet.google.com'), isTrue);
  });
}
