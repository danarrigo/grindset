import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// What was found per icon. A null colour is an icon without one of its own:
/// black, white or grey.
final _found = Expando<({Color? color})>();

/// The colour people know [icon] by, once [findIconColor] has looked.
({Color? color})? foundIconColor(Uint8List icon) => _found[icon];

/// Looks for the strongest colour in [icon] and remembers it.
Future<void> findIconColor(Uint8List icon) async {
  if (_found[icon] != null) return;
  Color? color;
  try {
    final codec = await ui.instantiateImageCodec(
      icon,
      targetWidth: _side,
      targetHeight: _side,
    );
    final image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    image.dispose();
    codec.dispose();
    if (pixels != null) color = strongestColor(pixels.buffer.asUint8List());
  } catch (_) {
    // An icon that can't be read stays without a colour.
  }
  _found[icon] = (color: color);
}

const _side = 24;

/// The average of the most common hue among straight RGBA [pixels], or null
/// when next to nothing in them has a colour.
@visibleForTesting
Color? strongestColor(Uint8List pixels) {
  const bins = 24;
  final weights = List.filled(bins, 0.0);
  final sums = List.generate(bins, (_) => [0.0, 0.0, 0.0]);
  var opaque = 0;
  var coloured = 0;
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    opaque++;
    final colour = Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2]);
    final hsv = HSVColor.fromColor(colour);
    final chroma = hsv.saturation * hsv.value;
    if (chroma < .2) continue;
    coloured++;
    final bin = (hsv.hue / 360 * bins).floor() % bins;
    weights[bin] += chroma;
    for (var c = 0; c < 3; c++) {
      sums[bin][c] += pixels[i + c] * chroma;
    }
  }
  if (coloured == 0 || coloured < opaque * .06) return null;
  // Neighbouring hues count together, so a gradient is one colour.
  double around(int bin) =>
      weights[(bin + bins - 1) % bins] +
      weights[bin] +
      weights[(bin + 1) % bins];
  var best = 0;
  for (var bin = 1; bin < bins; bin++) {
    if (around(bin) > around(best)) best = bin;
  }
  final channels = [
    for (var c = 0; c < 3; c++)
      ([
                for (final bin in [best + bins - 1, best, best + 1])
                  sums[bin % bins][c],
              ].reduce((a, b) => a + b) /
              around(best))
          .round()
          .clamp(0, 255),
  ];
  return Color.fromARGB(255, channels[0], channels[1], channels[2]);
}

/// Colours for what belongs to one app: a surface with its text and its quiet
/// text, and a stronger one for bars.
typedef AppTint = ({Color surface, Color ink, Color quiet, Color bar});

final _tints = <(int, Brightness), AppTint>{};

/// The tint of an app known by the colour [seed], or a neutral one. The
/// surface takes only its hue, so all are equally strong and their text stays
/// readable in light and dark. The bar keeps the colour as it is, unless it
/// would be too faint to see.
AppTint appTint(ColorScheme colors, Color? seed) {
  if (seed == null) {
    return (
      surface: colors.surfaceContainerHighest,
      ink: colors.onSurface,
      quiet: colors.onSurfaceVariant,
      bar: colors.outline,
    );
  }
  return _tints[(seed.toARGB32(), colors.brightness)] ??= () {
    final own = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: colors.brightness,
    );
    final surface = _tinted(colors.surface, own.primaryContainer);
    return (
      surface: surface,
      ink: own.onPrimaryContainer,
      quiet: Color.lerp(surface, own.onPrimaryContainer, .85)!,
      bar: _visible(seed, on: colors.surfaceContainerLow),
    );
  }();
}

/// [surface] moved toward [tint] by the same distance for every hue. At equal
/// lightness, a teal would glow beside a pink.
Color _tinted(Color surface, Color tint) {
  final apart = math.sqrt(
    math.pow(tint.r - surface.r, 2) +
        math.pow(tint.g - surface.g, 2) +
        math.pow(tint.b - surface.b, 2),
  );
  final reach = surface.computeLuminance() > .5 ? .17 : .24;
  return apart <= reach ? tint : Color.lerp(surface, tint, reach / apart)!;
}

/// How far apart two colours are in lightness, from 1 to 21, as WCAG counts.
double contrastOf(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Color _visible(Color color, {required Color on}) {
  final toward = on.computeLuminance() > .5 ? Colors.black : Colors.white;
  var visible = color;
  for (var step = 1; contrastOf(visible, on) < 3 && step < 20; step++) {
    visible = Color.lerp(color, toward, step / 20)!;
  }
  return visible;
}

const _spare = [
  Color(0xFF00897B),
  Color(0xFF5E35B1),
  Color(0xFF1E88E5),
  Color(0xFFC79100),
  Color(0xFF3949AB),
  Color(0xFF8D6E63),
];

/// A colour for an app that has no icon here, the same on every device.
Color spareColor(String key) {
  var hash = 0;
  for (final unit in key.codeUnits) {
    hash = (hash * 31 + unit) & 0x3fffffff;
  }
  return _spare[hash % _spare.length];
}
