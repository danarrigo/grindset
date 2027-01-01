import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/activity.dart';

/// Where a block is or would be: the UTC midnight of the date it starts on,
/// and its times. An end before the start is on the next day.
typedef LockSlot = ({DateTime day, int startMinute, int endMinute});

/// The part of a block in one day's column.
class _Segment {
  _Segment(this.block, this.column, this.from, this.until);
  final LockOccurrence block;
  final int column;

  /// Minutes of the column's day.
  final int from;
  final int until;

  bool get head => from > 0 || block.startMinute == 0;
  bool get tail => until < 1440 || block.endMinute == 0;
  int lane = 0;
  int lanes = 1;
}

enum _DragMode { create, move, start, end }

class _Drag {
  _Drag(this.mode, this.column, this.minute, this.slot, [this.segment]);
  final _DragMode mode;

  /// Where the pointer went down.
  final int column;
  final double minute;
  LockSlot slot;
  final _Segment? segment;
  bool changed = false;

  /// Let go of, while the page asks what to change.
  bool done = false;
}

/// The 24 hours of [days] with the blocks of [schedule]. A mouse drags right
/// away; a finger holds first, so that it can scroll.
class LockWeekGrid extends StatefulWidget {
  const LockWeekGrid({
    super.key,
    required this.schedule,
    required this.days,
    required this.now,
    required this.hourHeight,
    required this.gutter,
    required this.onCreate,
    required this.onOpen,
    required this.onMove,
  });
  final LockSchedule schedule;

  /// UTC midnights of the dates shown.
  final List<DateTime> days;

  /// Now, in the account's timezone.
  final DateTime now;
  final double hourHeight;
  final double gutter;

  /// Each keeps showing the change until its future is done.
  final Future<void> Function(LockSlot slot) onCreate;
  final Future<void> Function(LockOccurrence block, LockSlot slot) onMove;
  final void Function(LockOccurrence block) onOpen;

  static const snap = 15;

  @override
  State<LockWeekGrid> createState() => _LockWeekGridState();
}

class _LockWeekGridState extends State<LockWeekGrid> {
  static const _longest = 1440 - LockWeekGrid.snap;
  _Drag? _drag;
  double _width = 0;

  double get _columnWidth => (_width - widget.gutter) / widget.days.length;
  double _y(num minute) => minute / 60 * widget.hourHeight;

  List<_Segment> get _segments {
    final all = <_Segment>[];
    for (final (column, day) in widget.days.indexed) {
      final segments = [
        for (final block in widget.schedule.startingOn(
          day.subtract(const Duration(days: 1)),
        ))
          if (block.untilMinute > 1440)
            _Segment(block, column, 0, block.untilMinute - 1440),
        for (final block in widget.schedule.startingOn(day))
          _Segment(
            block,
            column,
            block.startMinute,
            math.min(block.untilMinute, 1440),
          ),
      ]..sort((a, b) => a.from.compareTo(b.from));
      _layOut(segments);
      all.addAll(segments);
    }
    return all;
  }

  /// Puts overlapping blocks of a day side by side.
  static void _layOut(List<_Segment> segments) {
    var group = <_Segment>[];
    var ends = <int>[];
    void close() {
      for (final segment in group) {
        segment.lanes = ends.length;
      }
      group = [];
      ends = [];
    }

    for (final segment in segments) {
      if (ends.every((end) => end <= segment.from)) close();
      final free = ends.indexWhere((end) => end <= segment.from);
      if (free < 0) {
        segment.lane = ends.length;
        ends.add(segment.until);
      } else {
        segment.lane = free;
        ends[free] = segment.until;
      }
      group.add(segment);
    }
    close();
  }

  Rect _rect(_Segment segment) {
    final lane = (_columnWidth - 4) / segment.lanes;
    return Rect.fromLTWH(
      widget.gutter + segment.column * _columnWidth + 2 + segment.lane * lane,
      _y(segment.from),
      lane,
      math.max(_y(segment.until - segment.from), 12),
    );
  }

  int _columnAt(Offset at) => ((at.dx - widget.gutter) / _columnWidth)
      .floor()
      .clamp(0, widget.days.length - 1);

  double _minuteAt(Offset at) =>
      (at.dy / widget.hourHeight * 60).clamp(0, 1440).toDouble();

  static int _snapped(num minute) =>
      (minute / LockWeekGrid.snap).round() * LockWeekGrid.snap;

  /// The slot from [start] to [end], in minutes from midnight of [day].
  static LockSlot _slot(DateTime day, int start, int end) {
    final days = (start / 1440).floor();
    return (
      day: day.add(Duration(days: days)),
      startMinute: start - days * 1440,
      endMinute: (end - days * 1440) % 1440,
    );
  }

  void _start(Offset at, {required bool touch}) {
    if (_drag != null || at.dx < widget.gutter) return;
    final column = _columnAt(at);
    final minute = _minuteAt(at);
    final segment = _segments.where((s) => _rect(s).contains(at)).lastOrNull;
    if (segment == null) {
      final start = _floored(minute);
      _drag = _Drag(
        _DragMode.create,
        column,
        minute,
        _slot(widget.days[column], start, start + 60),
      );
    } else {
      final rect = _rect(segment);
      final edge = math.min(touch ? 16.0 : 8.0, rect.height / 3);
      final mode = segment.head && at.dy - rect.top <= edge
          ? _DragMode.start
          : segment.tail && rect.bottom - at.dy <= edge
          ? _DragMode.end
          : _DragMode.move;
      final block = segment.block;
      _drag = _Drag(mode, column, minute, (
        day: block.day,
        startMinute: block.startMinute,
        endMinute: block.endMinute,
      ), segment);
    }
    if (touch) HapticFeedback.selectionClick();
    setState(() {});
  }

  /// The quarter hour [minute] is in, leaving room for an hour before
  /// midnight.
  static int _floored(double minute) => math.min(
    (minute / LockWeekGrid.snap).floor() * LockWeekGrid.snap,
    1440 - 60,
  );

  void _update(Offset at) {
    final drag = _drag;
    if (drag == null || drag.done) return;
    const snap = LockWeekGrid.snap;
    final minute = _minuteAt(at);
    final LockSlot slot;
    if (drag.mode == _DragMode.create) {
      final down = minute >= drag.minute;
      final anchor = down
          ? math.min((drag.minute / snap).floor() * snap, 1440 - snap)
          : math.max((drag.minute / snap).ceil() * snap, snap);
      final start = down ? anchor : math.min(_snapped(minute), anchor - snap);
      final end = down ? math.max(_snapped(minute), anchor + snap) : anchor;
      slot = _slot(
        widget.days[drag.column],
        start,
        math.min(end, start + _longest),
      );
    } else {
      final segment = drag.segment!;
      final block = segment.block;
      final start = block.startMinute;
      final end = block.untilMinute;
      final int shortest = math.min(snap, end - start);
      // Minutes from midnight of the column to those from the block's day.
      final offset =
          widget.days[drag.column].difference(block.day).inDays * 1440;
      switch (drag.mode) {
        case _DragMode.start:
          final next = math.min(
            math.max(
              _snapped(minute) + offset,
              math.max(end - _longest, offset),
            ),
            end - shortest,
          );
          slot = _slot(block.day, next, end);
        case _DragMode.end:
          final next = math.min(
            math.max(_snapped(minute) + offset, start + shortest),
            start + _longest,
          );
          slot = _slot(block.day, start, next);
        case _DragMode.move || _DragMode.create:
          final moved = minute - drag.minute;
          var next = moved.abs() < snap / 2 ? start : _snapped(start + moved);
          // Only the part after midnight can push the start a day back.
          if (segment.head) next = math.min(math.max(next, 0), 1440 - snap);
          final day = block.day.add(
            Duration(days: _columnAt(at) - drag.column),
          );
          slot = _slot(day, next, next + end - start);
      }
    }
    if (drag.mode == _DragMode.create || slot != drag.slot) {
      setState(() {
        drag.slot = slot;
        drag.changed = true;
      });
    }
  }

  Future<void> _end() async {
    final drag = _drag;
    if (drag == null || drag.done) return;
    drag.done = true;
    final block = drag.segment?.block;
    final same =
        block != null &&
        drag.slot ==
            (
              day: block.day,
              startMinute: block.startMinute,
              endMinute: block.endMinute,
            );
    if (same) {
      setState(() => _drag = null);
      // Held without moving, it opens as a tap does.
      if (!drag.changed) widget.onOpen(block);
      return;
    }
    await (block == null
        ? widget.onCreate(drag.slot)
        : widget.onMove(block, drag.slot));
    if (mounted) setState(() => _drag = null);
  }

  void _cancel() {
    if (_drag != null && !_drag!.done) setState(() => _drag = null);
  }

  Future<void> _tap(Offset at) async {
    if (_drag != null || at.dx < widget.gutter) return;
    final column = _columnAt(at);
    final start = math.min((_minuteAt(at) / 30).floor() * 30, 1440 - 60);
    final drag = _Drag(
      _DragMode.create,
      column,
      start.toDouble(),
      _slot(widget.days[column], start, start + 60),
    )..done = true;
    setState(() => _drag = drag);
    await widget.onCreate(drag.slot);
    if (mounted) setState(() => _drag = null);
  }

  String _hourLabel(BuildContext context, int hour) =>
      MediaQuery.alwaysUse24HourFormatOf(context)
      ? '${'$hour'.padLeft(2, '0')}:00'
      : '${hour % 12 == 0 ? 12 : hour % 12} ${hour < 12 ? 'AM' : 'PM'}';

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _width = constraints.maxWidth;
      final colors = Theme.of(context).colorScheme;
      final drag = _drag;
      final now = widget.now;
      final today = widget.days.indexWhere(
        (day) =>
            day.year == now.year &&
            day.month == now.month &&
            day.day == now.day,
      );
      final nowMinute = now.hour * 60 + now.minute;
      return RawGestureDetector(
        gestures: {
          PanGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                () => PanGestureRecognizer(
                  supportedDevices: const {
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.stylus,
                  },
                ),
                (pan) => pan
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((d) => _start(d.localPosition, touch: false))
                  ..onUpdate = ((d) => _update(d.localPosition))
                  ..onEnd = ((_) => _end())
                  ..onCancel = _cancel,
              ),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  supportedDevices: const {PointerDeviceKind.touch},
                ),
                (press) => press
                  ..onLongPressStart = ((d) =>
                      _start(d.localPosition, touch: true))
                  ..onLongPressMoveUpdate = ((d) => _update(d.localPosition))
                  ..onLongPressEnd = ((_) => _end())
                  ..onLongPressCancel = _cancel,
              ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: (details) => _tap(details.localPosition),
          child: SizedBox(
            height: widget.hourHeight * 24,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (today >= 0)
                  Positioned(
                    left: widget.gutter + today * _columnWidth,
                    top: 0,
                    bottom: 0,
                    width: _columnWidth,
                    child: ColoredBox(
                      color: colors.primary.withValues(alpha: .05),
                    ),
                  ),
                for (var hour = 0; hour < 24; hour++) ...[
                  Positioned(
                    left: widget.gutter,
                    right: 0,
                    top: _y(hour * 60),
                    child: const Divider(height: 0),
                  ),
                  if (hour > 0)
                    Positioned(
                      left: 0,
                      width: widget.gutter - 8,
                      top: _y(hour * 60),
                      child: FractionalTranslation(
                        translation: const Offset(0, -.5),
                        child: Text(
                          _hourLabel(context, hour),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
                for (var column = 0; column < widget.days.length; column++)
                  Positioned(
                    left: widget.gutter + column * _columnWidth,
                    top: 0,
                    bottom: 0,
                    child: const VerticalDivider(width: 0),
                  ),
                for (final segment in _segments)
                  Positioned.fromRect(
                    rect: _rect(segment),
                    child: _BlockTile(
                      segment: segment,
                      faded:
                          drag?.segment?.block.day == segment.block.day &&
                          identical(
                            drag?.segment?.block.window,
                            segment.block.window,
                          ) &&
                          identical(
                            drag?.segment?.block.event,
                            segment.block.event,
                          ),
                      onOpen: () => widget.onOpen(segment.block),
                    ),
                  ),
                if (drag != null) ..._preview(context, drag.slot),
                if (today >= 0)
                  Positioned(
                    key: const ValueKey('lock-now'),
                    left: widget.gutter + today * _columnWidth - 4,
                    width: _columnWidth + 4,
                    top: _y(nowMinute) - 4,
                    height: 8,
                    child: IgnorePointer(
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: colors.error,
                              shape: BoxShape.circle,
                            ),
                          ),
                          Expanded(
                            child: Container(height: 1.5, color: colors.error),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _preview(BuildContext context, LockSlot slot) {
    final colors = Theme.of(context).colorScheme;
    final until =
        slot.endMinute + (slot.endMinute < slot.startMinute ? 1440 : 0);
    Widget part(int column, int from, int end, {required bool label}) =>
        Positioned(
          left: widget.gutter + column * _columnWidth + 2,
          width: _columnWidth - 4,
          top: _y(from),
          height: math.max(_y(end - from), 12),
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('lock-preview'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: .85),
                borderRadius: BorderRadius.circular(6),
              ),
              child: label
                  ? OverflowBox(
                      alignment: Alignment.topLeft,
                      maxHeight: double.infinity,
                      child: Text(
                        _timeRange(context, slot.startMinute, slot.endMinute),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: colors.onPrimary,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        );
    final column = widget.days.indexOf(slot.day);
    final next = widget.days.indexOf(slot.day.add(const Duration(days: 1)));
    return [
      if (column >= 0)
        part(column, slot.startMinute, math.min(until, 1440), label: true),
      if (next >= 0 && until > 1440)
        part(next, 0, until - 1440, label: column < 0),
    ];
  }
}

String _timeRange(BuildContext context, int start, int end) {
  String time(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);
  return '${time(start)} – ${time(end)}';
}

/// Weekly blocks are tinted with a repeat mark; one-off blocks are outlined
/// with a date mark.
class _BlockTile extends StatelessWidget {
  const _BlockTile({
    required this.segment,
    required this.faded,
    required this.onOpen,
  });
  final _Segment segment;
  final bool faded;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final block = segment.block;
    final weekly = block.window != null;
    const round = Radius.circular(6);
    final radius = BorderRadius.vertical(
      top: segment.head ? round : Radius.zero,
      bottom: segment.tail ? round : Radius.zero,
    );
    final range = _timeRange(context, block.startMinute, block.endMinute);
    final day = MaterialLocalizations.of(context).formatMediumDate(block.day);
    final fill = weekly
        ? Color.alphaBlend(colors.primary.withValues(alpha: .2), colors.surface)
        : colors.surface;
    return Opacity(
      opacity: faded ? .35 : 1,
      child: Semantics(
        button: true,
        label: '${weekly ? 'Weekly' : 'One-off'} block, $day, $range',
        excludeSemantics: true,
        onTap: onOpen,
        child: Material(
          key: ValueKey(
            'lock-block-${weekly ? 'weekly' : 'once'}-${dateKey(block.day)}-'
            '${block.startMinute}${segment.from < block.startMinute ? '-tail' : ''}',
          ),
          color: fill,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: weekly
                ? BorderSide(color: colors.surface)
                : BorderSide(color: colors.primary, width: 1.5),
          ),
          child: InkWell(
            onTap: onOpen,
            child: Stack(
              children: [
                if (weekly)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 3,
                    child: ColoredBox(color: colors.primary),
                  ),
                Positioned.fill(
                  left: 8,
                  top: 3,
                  right: 4,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      maxHeight: double.infinity,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(
                                  weekly
                                      ? Icons.repeat_rounded
                                      : Icons.event_rounded,
                                  size: 13,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                            TextSpan(text: range),
                          ],
                        ),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
                for (final top in [
                  if (segment.head) true,
                  if (segment.tail) false,
                ])
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top ? 0 : null,
                    bottom: top ? null : 0,
                    height: 8,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.resizeUpDown,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
