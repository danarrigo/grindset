import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../app_controller.dart';
import '../core/day_blocks.dart';
import 'appearance.dart';
import 'icon_color.dart';
import 'source_label.dart';

/// A time of day in the account's timezone, as in "9:02 AM".
String clockOf(BuildContext context, AppController c, DateTime at) =>
    TimeOfDay.fromDateTime(tz.TZDateTime.from(at, c.location)).format(context);

String clockRange(
  BuildContext context,
  AppController c,
  DateTime start,
  DateTime end,
) => '${clockOf(context, c, start)} – ${clockOf(context, c, end)}';

String usedLabel(Duration value) =>
    value < const Duration(minutes: 1) ? 'Under 1 min' : durationLabel(value);

/// The bar beside the blocks, and its mark in the day's totals.
class FocusBar extends StatelessWidget {
  const FocusBar({super.key});
  static const width = 6.0;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary,
      borderRadius: BorderRadius.circular(width / 2),
    ),
    child: const SizedBox(width: width),
  );
}

/// The hours of a day with its [blocks], and its [focus] sessions beside them.
class DayTimeline extends StatelessWidget {
  const DayTimeline({
    super.key,
    required this.controller,
    required this.from,
    required this.until,
    required this.today,
    required this.blocks,
    required this.focus,
    required this.nameOf,
    required this.tintOf,
    required this.onOpen,
    this.nowKey,
  });
  final AppController controller;

  /// The day's start, and its end or now.
  final DateTime from;
  final DateTime until;
  final bool today;
  final List<DayBlock> blocks;
  final List<(DateTime, DateTime)> focus;
  final String Function(BlockApp app) nameOf;
  final AppTint Function(BlockApp app) tintOf;
  final void Function(DayBlock block) onOpen;

  /// On the mark for now, to scroll to.
  final Key? nowKey;

  static const _hourHeight = 92.0;
  static const _foldedHeight = 40.0;
  static const _gap = 2.0;

  int _hourOf(DateTime at) => at.difference(from).inMinutes ~/ 60;

  DateTime _hour(int hour) => from.add(Duration(hours: hour));

  /// The hours any block or focus session touches. An end on the hour belongs
  /// to the hour before it.
  Set<int> get _busy => {
    for (final (start, end) in [
      for (final block in blocks) (block.start, block.end),
      ...focus,
    ])
      for (
        var hour = _hourOf(start);
        hour <= _hourOf(end.subtract(const Duration(microseconds: 1)));
        hour++
      )
        hour,
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final hourHeight = _hourHeight * scale;
    final slotHeight = hourHeight / 4;
    // Room above the first line for half of its label.
    final headroom = 8 * scale;
    final gutter = 42 * scale + 10;
    final left = gutter + (focus.isEmpty ? 2 : FocusBar.width + 6);

    final busy = _busy;
    final rows = calendarRows(
      busy,
      busy.reduce(math.min),
      today ? _hourOf(until) : busy.reduce(math.max),
    );
    final tops = <double>[headroom];
    for (final row in rows) {
      tops.add(
        tops.last + (row.hours > 1 ? _foldedHeight * scale : hourHeight),
      );
    }
    double y(DateTime at) {
      final hours =
          at.difference(from).inMicroseconds / Duration.microsecondsPerHour;
      var i = 0;
      while (i + 1 < rows.length && hours >= rows[i + 1].hour) {
        i++;
      }
      final part = (hours - rows[i].hour) / rows[i].hours;
      return tops[i] + part * (tops[i + 1] - tops[i]);
    }

    final now = today ? y(until) : null;
    final quiet = TextStyle(
      fontSize: 12,
      height: 1.3,
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget line(double top) => Positioned(
      top: top,
      left: gutter,
      right: 0,
      height: 1,
      child: ColoredBox(color: colors.outlineVariant),
    );
    Widget label(double top, String text, {TextStyle? style}) => Positioned(
      top: top - headroom,
      left: 0,
      width: gutter - 10,
      child: Text(
        text,
        textAlign: TextAlign.end,
        maxLines: 1,
        softWrap: false,
        style: style ?? quiet,
      ),
    );

    return SizedBox(
      height: tops.last + headroom,
      child: Stack(
        children: [
          for (final (i, row) in rows.indexed) ...[
            line(tops[i]),
            if (now == null || (now - tops[i]).abs() > 15 * scale)
              label(tops[i], _hourLabel(context, _hour(row.hour))),
            if (row.hours > 1)
              Positioned(
                top: tops[i],
                left: left,
                right: 0,
                height: tops[i + 1] - tops[i],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Nothing until ${clockOf(context, controller, _hour(row.hour + row.hours))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: quiet,
                  ),
                ),
              ),
          ],
          line(tops.last),
          for (final (start, end) in focus)
            Positioned(
              top: y(start),
              left: gutter,
              width: FocusBar.width,
              height: math.max(FocusBar.width, y(end) - y(start)),
              child: Tooltip(
                message:
                    'Focused ${clockRange(context, controller, start, end)}',
                child: const FocusBar(),
              ),
            ),
          for (final block in blocks)
            () {
              // At least a quarter hour high, and always inside its own
              // quarter hours, so no block covers the next one.
              final slots =
                  (block.end.difference(from).inMicroseconds /
                          blockSlot.inMicroseconds)
                      .ceil();
              final top = math.min(
                y(block.start),
                y(from.add(blockSlot * (slots - 1))),
              );
              final height = math.max(slotHeight, y(block.end) - top) - _gap;
              return Positioned(
                top: top + _gap / 2,
                left: left,
                right: 0,
                height: height,
                child: _BlockTile(
                  controller: controller,
                  block: block,
                  height: height,
                  scale: scale,
                  name: nameOf(block.main),
                  others: _others(block),
                  tint: tintOf(block.main),
                  onTap: () => onOpen(block),
                ),
              );
            }(),
          if (now != null) ...[
            label(
              now,
              'Now',
              style: quiet.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
            Positioned(
              key: nowKey,
              top: now - 4,
              left: gutter - 4,
              right: 0,
              height: 8,
              child: IgnorePointer(
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.onSurface,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 8),
                    ),
                    Expanded(
                      child: Container(height: 2, color: colors.onSurface),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// What else was open for a minute or more, as in "also Chrome, Discord
  /// and 2 more".
  String? _others(DayBlock block) {
    final names = [
      for (final app in block.apps.skip(1))
        if (app.used >= const Duration(minutes: 1)) nameOf(app),
    ];
    return switch (names.length) {
      0 => null,
      1 => 'also ${names.single}',
      2 => 'also ${names[0]} and ${names[1]}',
      _ => 'also ${names[0]}, ${names[1]} and ${names.length - 2} more',
    };
  }

  /// "9 AM", or the full time where hours are counted to 24 or do not start
  /// on the hour.
  String _hourLabel(BuildContext context, DateTime at) {
    final local = tz.TZDateTime.from(at, controller.location);
    if (local.minute != 0 || MediaQuery.alwaysUse24HourFormatOf(context)) {
      return clockOf(context, controller, at);
    }
    return '${local.hour % 12 == 0 ? 12 : local.hour % 12} '
        '${local.hour < 12 ? 'AM' : 'PM'}';
  }
}

class _BlockTile extends StatelessWidget {
  const _BlockTile({
    required this.controller,
    required this.block,
    required this.height,
    required this.scale,
    required this.name,
    required this.others,
    required this.tint,
    required this.onTap,
  });
  final AppController controller;
  final DayBlock block;
  final double height;
  final double scale;
  final String name;
  final String? others;
  final AppTint tint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final time = clockRange(context, controller, block.start, block.end);
    final length = usedLabel(block.main.used);
    // One line, two lines or three, by the height the time takes.
    final roomy = height >= 42 * scale;
    final tall = height >= 66 * scale;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final lines = tall
        ? [time, ?others]
        : roomy
        ? [narrow || others == null ? time : '$time · $others']
        : const <String>[];
    final quiet = TextStyle(
      fontSize: 12,
      height: 1.3,
      color: tint.quiet,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final radius = BorderRadius.circular(roomy ? 9 : 6);
    return Semantics(
      button: true,
      label: [name, time, length, ?others].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: tint.surface,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: roomy ? 10 : 7,
              vertical: tall
                  ? 8
                  : roomy
                  ? 4
                  : 0,
            ),
            child: Row(
              crossAxisAlignment: tall
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                SourceIcon(
                  controller: controller,
                  sources: block.main.sources.toList(),
                  name: name,
                  size: roomy ? 28 : 16,
                ),
                SizedBox(width: roomy ? 10 : 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: tall ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: roomy ? 14 : 12,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: tint.ink,
                        ),
                      ),
                      for (final line in lines)
                        Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: quiet,
                        ),
                    ],
                  ),
                ),
                // Large text on a phone needs the width for the name.
                if (!narrow || scale < 1.5) ...[
                  const SizedBox(width: 8),
                  Text(length, style: quiet),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
