import 'package:flutter_test/flutter_test.dart';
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
}
