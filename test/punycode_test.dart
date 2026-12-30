import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/punycode.dart';
import 'package:grindset/core/service_catalog.dart';

void main() {
  // As Chrome's URL() turns them round.
  const hosts = {
    'münchen.de': 'xn--mnchen-3ya.de',
    'bücher.example': 'xn--bcher-kva.example',
    'faß.de': 'xn--fa-hia.de',
    '例え.テスト': 'xn--r8jz45g.xn--zckzah',
    'правда.рф': 'xn--80aafi6cg.xn--p1ai',
    'москва.рф': 'xn--80adxhks.xn--p1ai',
    '中文.中国': 'xn--fiq228c.xn--fiqs8s',
    'مثال.إختبار': 'xn--mgbh0fb.xn--kgbechtv',
    'a-ü-b.com': 'xn--a--b-1ra.com',
    '💩.la': 'xn--ls8h.la',
    'plain-name.com': 'plain-name.com',
  };

  test('addresses with letters outside a-z turn into what browsers report', () {
    for (final MapEntry(key: written, value: sent) in hosts.entries) {
      expect(asciiHost(written), sent);
      expect(readableHost(sent), written);
    }
    expect(asciiHost('例え。テスト'), 'xn--r8jz45g.xn--zckzah');
  });

  test('a rule for one matches the page, and shows as people write it', () {
    expect(websiteHost('WWW.München.de'), 'xn--mnchen-3ya.de');
    expect(syncableSource('web:${websiteHost('münchen.de')}'), isTrue);
    expect(
      matchesSource('web:xn--mnchen-3ya.de', 'web:shop.xn--mnchen-3ya.de'),
      isTrue,
    );
    expect(sourceName('web:xn--mnchen-3ya.de'), 'münchen.de');
  });

  test('text that is no punycode stays as it is', () {
    for (final host in ['xn--', 'xn--a_b.com', 'xn--99999999.com']) {
      expect(readableHost(host), host);
    }
  });
}
