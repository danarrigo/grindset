import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../app_controller.dart';
import '../core/activity.dart';
import '../core/day_blocks.dart';
import '../core/focus_session.dart';
import '../core/service_catalog.dart';
import 'appearance.dart';
import 'day_timeline.dart';
import 'error_text.dart';
import 'icon_color.dart';
import 'source_label.dart';

/// A day of the week strip, with all the calendar shows of it.
typedef _Day = ({
  DateTime from,
  DateTime until,
  Duration used,
  List<DayBlock> blocks,
  List<BlockApp> apps,
});

/// A day as a calendar: a block for each stretch in which one app or site was
/// used most, under the week it is picked from.
class DayCalendar extends StatefulWidget {
  const DayCalendar({super.key, required this.controller, this.deviceId});
  final AppController controller;

  /// The device to show, or null for all of the account's devices.
  final String? deviceId;

  /// The days to pick from, today last: as many as a new device downloads.
  static const days = 7;

  @override
  State<DayCalendar> createState() => _DayCalendarState();
}

class _DayCalendarState extends State<DayCalendar> {
  /// The day shown, in days before today.
  int _back = 0;

  /// The usage of the days before today, yesterday first. Today's comes from
  /// the controller, which keeps it up to date.
  List<List<UsageInterval>>? _past;
  ({DateTime today, DateTime at})? _loaded;
  String? _error;
  int _generation = 0;

  ({Object? rows, String? device, DateTime from})? _pastFor;
  List<_Day> _pastDays = const [];
  ({Object rows, String? device, DateTime from, int minute})? _todayFor;
  _Day? _today;

  final _nowKey = GlobalKey();

  AppController get c => widget.controller;

  (DateTime, DateTime) _day(int back) {
    final today = tz.TZDateTime.from(c.now, c.location);
    return accountDay(
      tz.TZDateTime(c.location, today.year, today.month, today.day - back, 12),
      c.location,
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DayCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Past days change at midnight, in another timezone, and when another
    // device syncs late.
    final loaded = _loaded;
    if (loaded == null ||
        loaded.today != _day(0).$1 ||
        c.now.difference(loaded.at).abs() > const Duration(minutes: 1)) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final today = _day(0).$1;
    if (_loaded?.today != today) _past = null;
    _loaded = (today: today, at: c.now);
    final days = [
      for (var back = 1; back < DayCalendar.days; back++) _day(back),
    ];
    try {
      final rows = await c.store.usage(from: days.last.$1);
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = null;
        _past = [
          for (final (from, until) in days)
            [
              for (final row in rows)
                if (row.end.isAfter(from) && row.start.isBefore(until)) row,
            ],
        ];
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = 'Could not load past days: ${errorText(error)}');
    }
  }

  _Day _summary(List<UsageInterval> rows, DateTime from, DateTime until) {
    final mine = [
      for (final row in rows)
        if (widget.deviceId == null || row.deviceId == widget.deviceId) row,
    ];
    final blocks = dayBlocks(
      mine,
      from: from,
      until: until,
      keyOf: (source) => serviceFor(source)?.name ?? source,
    );
    final apps = blockTotals(blocks);
    c.requestAppDetails({for (final app in apps) ...app.sources});
    return (
      from: from,
      until: until,
      used: combinedUsage(mine, from: from, until: until),
      blocks: blocks,
      apps: apps,
    );
  }

  /// Today and the days before it, each worked out again only when its usage
  /// changed.
  List<_Day> _week() {
    final (from, end) = _day(0);
    final now = c.now;
    final today = (
      rows: c.usage as Object,
      device: widget.deviceId,
      from: from,
      minute: now.millisecondsSinceEpoch ~/ 60000,
    );
    if (today != _todayFor) {
      _todayFor = today;
      _today = _summary(c.usage, from, end.isBefore(now) ? end : now);
    }
    final past = (rows: _past, device: widget.deviceId, from: from);
    if (past != _pastFor) {
      _pastFor = past;
      _pastDays = [
        for (var back = 1; back < DayCalendar.days; back++)
          _summary(_past?[back - 1] ?? const [], _day(back).$1, _day(back).$2),
      ];
    }
    return [_today!, ..._pastDays];
  }

  String _name(BlockApp app) => serviceNamed(app.key) == null
      ? displayName(c, app.sources.first)
      : app.key;

  /// The app's own colours: its icon's, neutral until that was looked at, or
  /// spare ones when it has no icon here.
  AppTint _tint(BlockApp app) {
    final colors = Theme.of(context).colorScheme;
    final icon = installedIcon(c, app.sources) ?? c.siteLogo(app.sources);
    if (icon == null) {
      return appTint(
        colors,
        app.sources.any((s) => logoHost(s) != null)
            ? null
            : spareColor(app.key),
      );
    }
    final found = foundIconColor(icon);
    if (found == null) {
      findIconColor(icon).then((_) {
        if (mounted) setState(() {});
      });
    }
    return appTint(colors, found?.color);
  }

  void _showNow() {
    final mark = _nowKey.currentContext;
    if (mark == null) return;
    Scrollable.ensureVisible(
      mark,
      alignment: .8,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = _back == 0;
    final week = _week();
    final (:from, :until, :used, :blocks, :apps) = week[_back];
    final focus = <(DateTime, DateTime)>[
      for (final s in c.history)
        if (s.phase == SessionPhase.focus &&
            s.end.isAfter(from) &&
            s.start.isBefore(until))
          (
            s.start.isBefore(from) ? from : s.start,
            s.end.isAfter(until) ? until : s.end,
          ),
    ];
    final failed = !today && _error != null;
    final empty = blocks.isEmpty && focus.isEmpty;

    final header = <Widget>[
      _WeekStrip(
        days: week.reversed.toList(),
        dateOf: (day) => tz.TZDateTime.from(day.from, c.location),
        tintOf: _tint,
        selected: DayCalendar.days - 1 - _back,
        onSelected: (i) => setState(() => _back = DayCalendar.days - 1 - i),
      ),
      const SizedBox(height: 20),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(_title(from), style: theme.textTheme.titleLarge),
            if (today && !empty)
              TextButton.icon(
                onPressed: _showNow,
                icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                label: const Text('Jump to now'),
              ),
          ],
        ),
      ),
    ];
    if (failed || empty) {
      final loading = !today && _past == null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header,
          const SizedBox(height: 8),
          Text(
            failed
                ? _error!
                : loading
                ? ''
                : c.trackingEnabled || !today
                ? 'Nothing recorded this day.'
                : 'Turn on tracking in Settings to see your day here.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: failed ? theme.colorScheme.error : null,
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >=
            900 * math.max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
        final day = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...header,
            _totals(used, focus),
            if (!wide && apps.isNotEmpty) ...[
              const SizedBox(height: 16),
              _shares(apps),
            ],
            const SizedBox(height: 16),
            DayTimeline(
              controller: c,
              from: from,
              until: until,
              today: today,
              blocks: blocks,
              focus: focus,
              nameOf: _name,
              tintOf: _tint,
              onOpen: _details,
              nowKey: _nowKey,
            ),
            const SizedBox(height: 8),
            Text(
              'Each block is named after the app or site you used most. Select one to see everything in it.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        );
        if (!wide) return day;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: day,
                ),
              ),
            ),
            const SizedBox(width: 40),
            SizedBox(width: 260, child: apps.isEmpty ? null : _mostUsed(apps)),
          ],
        );
      },
    );
  }

  String _title(DateTime from) => switch (_back) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => MaterialLocalizations.of(
      context,
    ).formatMediumDate(tz.TZDateTime.from(from, c.location)),
  };

  /// The green mark also says what the bars beside the blocks are.
  Widget _totals(Duration used, List<(DateTime, DateTime)> focus) {
    final focused = combinedUsage([
      for (final (start, end) in focus)
        UsageInterval(id: '', deviceId: '', source: '', start: start, end: end),
    ]);
    final style = TextStyle(
      fontSize: 14,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Wrap(
      spacing: 20,
      runSpacing: 4,
      children: [
        Text('${durationLabel(used)} screen time', style: style),
        if (focus.isNotEmpty)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 14, child: FocusBar()),
              const SizedBox(width: 8),
              Flexible(
                child: Text('${durationLabel(focused)} focused', style: style),
              ),
            ],
          ),
      ],
    );
  }

  static const _namedShares = 4;

  /// Where the day went, in the colours of the blocks.
  Widget _shares(List<BlockApp> apps) {
    final colors = Theme.of(context).colorScheme;
    final all = apps.fold(Duration.zero, (sum, app) => sum + app.used);
    final named = apps.take(_namedShares).toList();
    final rest = named.fold(all, (left, app) => left - app.used);
    int share(Duration used) =>
        math.max(1, (used.inMicroseconds * 1000 / all.inMicroseconds).round());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 10,
              child: Row(
                spacing: 2,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final app in named)
                    Expanded(
                      flex: share(app.used),
                      child: ColoredBox(color: _tint(app).bar),
                    ),
                  if (rest > Duration.zero)
                    Expanded(
                      flex: share(rest),
                      child: ColoredBox(color: colors.surfaceContainerHighest),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final app in named)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: _tint(app).bar,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: const SizedBox.square(dimension: 10),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${_name(app)}  ',
                            style: TextStyle(color: colors.onSurface),
                          ),
                          TextSpan(text: usedLabel(app.used)),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _mostUsed(List<BlockApp> apps) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Most used', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      for (final app in apps.take(8)) _appRow(app, apps.first.used),
    ],
  );

  /// An app with its time, and a bar against the [longest].
  Widget _appRow(BlockApp app, Duration longest) {
    final theme = Theme.of(context);
    final name = _name(app);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SourceIcon(
            controller: c,
            sources: app.sources.toList(),
            name: name,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The time goes below a name that leaves it no room.
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                    Text(usedLabel(app.used), style: theme.textTheme.bodySmall),
                  ],
                ),
                const SizedBox(height: 4),
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: app.used.inMicroseconds / longest.inMicroseconds,
                      minHeight: 4,
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      color: _tint(app).bar,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _details(DayBlock block) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(clockRange(context, c, block.start, block.end)),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final app in block.apps) _appRow(app, block.main.used),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// The last days as bars of their screen time, in the colours of the apps used
/// most, to pick one from.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.days,
    required this.dateOf,
    required this.tintOf,
    required this.selected,
    required this.onSelected,
  });
  final List<_Day> days;
  final tz.TZDateTime Function(_Day day) dateOf;
  final AppTint Function(BlockApp app) tintOf;
  final int selected;
  final ValueChanged<int> onSelected;

  static const _barHeight = 56.0;
  static const _namedShares = 3;

  @override
  Widget build(BuildContext context) {
    final words = MaterialLocalizations.of(context);
    final longest = days.map((d) => d.used.inMicroseconds).reduce(math.max);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Row(
          children: [
            for (final (i, day) in days.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == selected,
                  label:
                      '${words.formatFullDate(dateOf(day))}, '
                      '${durationLabel(day.used)} screen time',
                  excludeSemantics: true,
                  onTap: () => onSelected(i),
                  child: InkWell(
                    key: ValueKey('day-$i'),
                    onTap: () => onSelected(i),
                    borderRadius: BorderRadius.circular(12),
                    child: _cell(context, i, longest),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, int i, int longest) {
    final colors = Theme.of(context).colorScheme;
    final day = days[i];
    final date = dateOf(day);
    final chosen = i == selected;
    final still = MediaQuery.disableAnimationsOf(context);
    final dateSize = MediaQuery.textScalerOf(context)
        .scale(28)
        .clamp(28.0, 44.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          SizedBox(
            height: _barHeight,
            child: AnimatedOpacity(
              opacity: chosen ? 1 : .45,
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 22,
                  height: longest == 0
                      ? 3
                      : math.max(
                          3,
                          _barHeight * day.used.inMicroseconds / longest,
                        ),
                  child: _bar(colors, day),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              // The localizations count weekdays from Sunday.
              MaterialLocalizations.of(context)
                  .narrowWeekdays[date.weekday % 7],
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: dateSize,
            child: AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: chosen ? colors.onSurface : null,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${date.day}',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: chosen
                            ? Theme.of(context).scaffoldBackgroundColor
                            : colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The most used apps from the bottom up, everything else on top.
  Widget _bar(ColorScheme colors, _Day day) {
    final all = day.apps.fold(Duration.zero, (sum, app) => sum + app.used);
    final named = day.apps.take(_namedShares).toList();
    final rest = named.fold(all, (left, app) => left - app.used);
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        verticalDirection: VerticalDirection.up,
        children: [
          for (final app in named)
            Expanded(
              flex: math.max(1, app.used.inSeconds),
              child: ColoredBox(color: tintOf(app).bar),
            ),
          if (rest > Duration.zero || named.isEmpty)
            Expanded(
              flex: math.max(1, rest.inSeconds),
              child: ColoredBox(color: colors.outlineVariant),
            ),
        ],
      ),
    );
  }
}
