import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/platform/site_logos.dart';

void main() {
  // A name that never resolves: the site cannot be reached.
  const host = 'grindset-logo-test.invalid';
  late Directory folder;
  late File file;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('grindset-logos-');
    file = File(
      '${folder.path}${Platform.pathSeparator}'
      'logo_${base64Url.encode(utf8.encode(host)).replaceAll('=', '')}',
    );
  });
  tearDown(() => folder.delete(recursive: true));

  test(
    'a logo past its month stays while the site cannot be reached',
    () async {
      await file.writeAsBytes([1, 2, 3]);
      final saved = DateTime.now().subtract(const Duration(days: 40));
      await file.setLastModified(saved);
      final logos = SiteLogos(folder);
      expect(await logos.load(host), [1, 2, 3]);
      expect(logos.cached(host), [1, 2, 3]);
      // Still old, so the next start asks the site again.
      expect(
        (await file.lastModified()).difference(saved).inMinutes.abs(),
        lessThan(1),
      );
    },
  );

  test('a site remembered without a logo, or never seen, has none', () async {
    expect(await SiteLogos(folder).load(host), isNull);
    await file.writeAsBytes([]);
    await file.setLastModified(
      DateTime.now().subtract(const Duration(days: 40)),
    );
    expect(await SiteLogos(folder).load(host), isNull);
  });

  test('icons come only from the site itself or below it', () {
    for (final (target, base, allowed) in [
      ('example.co.uk', 'example.co.uk', true),
      ('www.example.co.uk', 'example.co.uk', true),
      ('example.co.uk', 'www.example.co.uk', true),
      ('static.example.co.uk', 'example.co.uk', true),
      ('evil.co.uk', 'example.co.uk', false),
      ('co.uk', 'example.co.uk', false),
      ('evil.com.au', 'shop.com.au', false),
      ('evil.co.jp', 'shop.co.jp', false),
      ('someone.github.io', 'project.github.io', false),
      ('github.io', 'project.github.io', false),
      ('google.com', 'docs.google.com', false),
      ('notexample.com', 'example.com', false),
      ('example.com.evil.test', 'example.com', false),
      ('localhost', 'localhost', false),
    ]) {
      expect(
        SiteLogos.allowedTargetHost(target, base),
        allowed,
        reason: '$target for $base',
      );
    }
  });
}
