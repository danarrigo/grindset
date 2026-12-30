import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/app_controller.dart';
import 'package:grindset/core/activity.dart';
import 'package:grindset/data/local_store.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/ui/error_text.dart';
import 'package:grindset/ui/focus_profiles_panel.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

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

  testWidgets('a focus profile without a name is refused in plain words', (
    tester,
  ) async {
    tzdata.initializeTimeZones();
    final store = LocalStore.memory();
    final controller = AppController(store: store, tracker: NativeTracker());
    addTearDown(() async {
      controller.dispose();
      await store.close();
    });
    await controller.initialize(poll: false);
    await controller.saveRule(
      ActivityRule(
        id: 'v',
        name: 'Video',
        sources: ['web:youtube.com', 'android:com.google.android.youtube'],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FocusProfilesPanel(controller: controller),
          ),
        ),
      ),
    );
    await tester.tap(find.text('New profile'));
    await tester.pumpAndSettle();
    // The rule's apps go by name, not by their identifiers.
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.textContaining('web:'), findsNothing);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Name the profile (up to 60 characters) and select at least one rule.',
      ),
      findsOneWidget,
    );
  });
}
