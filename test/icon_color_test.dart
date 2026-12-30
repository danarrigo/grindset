import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/ui/appearance.dart';
import 'package:grindset/ui/icon_color.dart';

void main() {
  Uint8List pixels(Map<Color, int> counts) => Uint8List.fromList([
    for (final MapEntry(key: color, value: count) in counts.entries)
      for (var i = 0; i < count; i++) ...[
        (color.r * 255).round(),
        (color.g * 255).round(),
        (color.b * 255).round(),
        (color.a * 255).round(),
      ],
  ]);

  double hue(Color? color) => HSVColor.fromColor(color!).hue;

  test('the most common colour wins, white and black aside', () {
    final found = strongestColor(
      pixels({
        Colors.white: 300,
        Colors.black: 100,
        const Color(0xFFFF0033): 120,
        const Color(0xFF3366FF): 40,
      }),
    );
    expect(hue(found), closeTo(348, 6));
  });

  test('neighbouring hues of a gradient count together', () {
    final found = strongestColor(
      pixels({
        const Color(0xFFFF33AA): 50,
        const Color(0xFFFF33CC): 50,
        const Color(0xFFFF3388): 50,
        const Color(0xFF33CC66): 80,
      }),
    );
    expect(hue(found), inInclusiveRange(300, 345));
  });

  test('a black and white icon has no colour of its own', () {
    expect(
      strongestColor(pixels({Colors.white: 200, Colors.black: 300})),
      isNull,
    );
    // Nor do a few coloured pixels at its edge.
    expect(
      strongestColor(pixels({Colors.black: 500, const Color(0xFFFF0000): 20})),
      isNull,
    );
    expect(strongestColor(Uint8List(0)), isNull);
    expect(strongestColor(pixels({const Color(0x10FF0000): 100})), isNull);
  });

  testWidgets('an icon is looked at once, one that is broken too', (
    tester,
  ) async {
    // One red pixel.
    final red = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final broken = Uint8List.fromList([1, 2, 3]);
    expect(foundIconColor(red), isNull);
    await tester.runAsync(() async {
      await findIconColor(red);
      await findIconColor(broken);
    });
    expect(hue(foundIconColor(red)!.color), closeTo(0, 2));
    expect(foundIconColor(broken), (color: null));
  });

  for (final brightness in Brightness.values) {
    test('text stays readable on every tint in ${brightness.name} mode', () {
      final colors = grindsetTheme(brightness).colorScheme;
      for (final seed in [
        null,
        for (var hue = 0.0; hue < 360; hue += 10)
          for (final value in [.35, .7, 1.0])
            HSVColor.fromAHSV(1, hue, .9, value).toColor(),
      ]) {
        final tint = appTint(colors, seed);
        final what = 'seed $seed';
        expect(
          contrastOf(tint.ink, tint.surface),
          greaterThan(4.5),
          reason: what,
        );
        expect(
          contrastOf(tint.quiet, tint.surface),
          greaterThan(4.5),
          reason: what,
        );
        expect(
          contrastOf(tint.bar, colors.surfaceContainerLow),
          greaterThanOrEqualTo(3),
          reason: what,
        );
      }
    });
  }

  test('an app without an icon keeps its spare colour', () {
    final color = spareColor('android:com.example.game');
    expect(spareColor('android:com.example.game'), color);
    expect(
      {for (var i = 0; i < 40; i++) spareColor('android:com.app$i')}.length,
      greaterThan(3),
    );
  });
}
