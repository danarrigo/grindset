import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/core/site_limit.dart';

void main() {
  test('a rule name stays within what the server accepts', () {
    final host = '${'a' * 60}.${'b' * 60}.${'c' * 60}.${'d' * 60}.org';
    expect(host.length, greaterThan(120));
    final rule = siteLimitRule('r', host, 15);
    expect(rule.name.length, 120);
    expect(rule.sources, {'web:$host'});
    expect(
      siteLimitRule('r', 'notes.example.org', 15).name,
      'notes.example.org',
    );
  });

  for (final host in [
    'meet.google.com',
    'calendar.google.com',
    'classroom.google.com',
    'scholar.google.com',
  ]) {
    test('limiting $host leaves the rest of Google open', () {
      final rule = siteLimitRule('r', host, 15);
      expect(rule.name, isNot('Google Search'));
      for (final other in ['docs.google.com', 'google.com', 'mail.google.com']) {
        expect(siteLimits([rule], other), isEmpty, reason: other);
      }
      expect(siteLimits([rule], host), [rule]);
      expect(limitsOnlySite(rule, host), isTrue);
      expect(
        rule.sources.where((s) => s.startsWith('web:')),
        ['web:$host'],
      );
    });
  }

  test('a saved google.com rule still covers every Google site', () {
    final rule = ActivityRule(
      id: 'g',
      name: 'Google Search',
      sources: ['web:google.com'],
      dailyMinutes: 30,
    );
    for (final host in ['meet.google.com', 'scholar.google.com']) {
      expect(siteLimits([rule], host), [rule]);
    }
  });
}
