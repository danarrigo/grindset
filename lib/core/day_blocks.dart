import 'activity.dart';

/// One app in a block: every source that counts as it, and its time there.
typedef BlockApp = ({String key, Set<String> sources, Duration used});

/// A stretch of the day in which the first of [apps] was used most.
class DayBlock {
  const DayBlock({
    required this.start,
    required this.end,
    required this.used,
    required this.apps,
  });

  /// The first and last use in it, of any app.
  final DateTime start;
  final DateTime end;

  /// Time any app was open, overlapping time counted once.
  final Duration used;

  /// Most used first.
  final List<BlockApp> apps;

  BlockApp get main => apps.first;
}

/// A day has hundreds of records, many of seconds. Each quarter hour goes to
/// the app used most in it, so blocks never overlap and stay readable.
const blockSlot = Duration(minutes: 15);

/// Quarter hours with less use than this are left out: an app flashing by.
const minimumSlotUse = Duration(seconds: 30);

/// Use of the same app further apart than this makes separate blocks.
const maximumBlockGap = Duration(minutes: 10);

typedef _Span = (DateTime, DateTime);

Duration _union(List<_Span> spans) => combinedUsage([
  for (final (start, end) in spans)
    UsageInterval(id: '', deviceId: '', source: '', start: start, end: end),
]);

/// [spans] without the time in [cuts].
Iterable<_Span> _without(_Span span, List<_Span> cuts) sync* {
  var from = span.$1;
  for (final (start, end) in cuts) {
    if (!end.isAfter(from) || !start.isBefore(span.$2)) continue;
    if (start.isAfter(from)) yield (from, start);
    from = end;
  }
  if (span.$2.isAfter(from)) yield (from, span.$2);
}

/// The blocks of [intervals] between [from], the start of the day, and
/// [until], in order. [keyOf] says which app a source counts as. A site's
/// time counts as the site, not as the browser it was open in.
List<DayBlock> dayBlocks(
  Iterable<UsageInterval> intervals, {
  required DateTime from,
  required DateTime until,
  required String Function(String source) keyOf,
}) {
  final clipped = [
    for (final i in intervals)
      if (i.end.isAfter(from) && i.start.isBefore(until))
        (
          device: i.deviceId,
          source: i.source,
          span: (
            i.start.isBefore(from) ? from : i.start,
            i.end.isAfter(until) ? until : i.end,
          ),
        ),
  ];
  final sites = <String, List<_Span>>{};
  for (final piece in clipped) {
    if (piece.source.startsWith('web:')) {
      (sites[piece.device] ??= []).add(piece.span);
    }
  }
  for (final spans in sites.values) {
    spans.sort((a, b) => a.$1.compareTo(b.$1));
  }

  final slots =
      <int, Map<String, ({Set<String> sources, List<_Span> spans})>>{};
  for (final piece in clipped) {
    final spans = piece.source.startsWith('windows:')
        ? _without(piece.span, sites[piece.device] ?? const [])
        : [piece.span];
    final key = keyOf(piece.source);
    for (final (start, end) in spans) {
      var at = start;
      while (at.isBefore(end)) {
        final slot =
            at.difference(from).inMicroseconds ~/ blockSlot.inMicroseconds;
        final next = from.add(blockSlot * (slot + 1));
        final stop = next.isBefore(end) ? next : end;
        final app = (slots[slot] ??= {})[key] ??= (sources: {}, spans: []);
        app.sources.add(piece.source);
        app.spans.add((at, stop));
        at = stop;
      }
    }
  }

  final blocks = <DayBlock>[];
  for (final slot in slots.keys.toList()..sort()) {
    final entries = slots[slot]!;
    final spans = [for (final app in entries.values) ...app.spans];
    final used = _union(spans);
    if (used < minimumSlotUse) continue;
    final next = DayBlock(
      start: spans.map((s) => s.$1).reduce((a, b) => a.isBefore(b) ? a : b),
      end: spans.map((s) => s.$2).reduce((a, b) => a.isAfter(b) ? a : b),
      used: used,
      apps: _ranked([
        for (final MapEntry(:key, value: app) in entries.entries)
          (key: key, sources: app.sources, used: _union(app.spans)),
      ]),
    );
    final last = blocks.lastOrNull;
    if (last != null &&
        last.main.key == next.main.key &&
        next.start.difference(last.end) <= maximumBlockGap) {
      blocks.last = _joined(last, next);
    } else {
      blocks.add(next);
    }
  }
  return blocks;
}

List<BlockApp> _ranked(List<BlockApp> apps) => apps
  ..sort((a, b) {
    final byTime = b.used.compareTo(a.used);
    return byTime != 0 ? byTime : a.key.compareTo(b.key);
  });

DayBlock _joined(DayBlock a, DayBlock b) {
  final apps = {for (final app in a.apps) app.key: app};
  _addTo(apps, b.apps);
  return DayBlock(
    start: a.start,
    end: b.end,
    used: a.used + b.used,
    apps: _ranked(apps.values.toList()),
  );
}

/// Every app in [blocks] with its time in all of them, most used first.
List<BlockApp> blockTotals(Iterable<DayBlock> blocks) {
  final totals = <String, BlockApp>{};
  for (final block in blocks) {
    _addTo(totals, block.apps);
  }
  return _ranked(totals.values.toList());
}

void _addTo(Map<String, BlockApp> totals, Iterable<BlockApp> apps) {
  for (final app in apps) {
    final same = totals[app.key];
    totals[app.key] = (
      key: app.key,
      sources: {...?same?.sources, ...app.sources},
      used: app.used + (same?.used ?? Duration.zero),
    );
  }
}

/// A row of the calendar: one hour, or [hours] quiet ones folded together.
typedef CalendarRow = ({int hour, int hours});

/// This many quiet hours in a row become one thin row.
const foldedHours = 3;

/// The rows from hour [first] through [last], counted from the start of the
/// day. Long stretches without a [busy] hour fold into one row, except at
/// [last], where today goes on.
List<CalendarRow> calendarRows(Set<int> busy, int first, int last) {
  final rows = <CalendarRow>[];
  for (var hour = first; hour <= last;) {
    var quiet = 0;
    while (hour + quiet < last && !busy.contains(hour + quiet)) {
      quiet++;
    }
    final hours = quiet >= foldedHours ? quiet : 1;
    rows.add((hour: hour, hours: hours));
    hour += hours;
  }
  return rows;
}
