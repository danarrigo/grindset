import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/ui/error_text.dart';

void main() {
  test('errors read as they were written, without Dart\'s own words', () {
    for (final (error, words) in <(Object, String)>[
      (StateError('Take a break first.'), 'Take a break first.'),
      (ArgumentError('Choose a time.'), 'Choose a time.'),
      (
        PlatformException(code: 'X', message: 'Allow it first.'),
        'Allow it first.',
      ),
      (TimeoutException(null), 'That took too long. Try again.'),
      ('Could not open your browser.', 'Could not open your browser.'),
      (const FormatException('Odd'), 'FormatException: Odd'),
    ]) {
      expect(errorText(error), words);
    }
  });
}
