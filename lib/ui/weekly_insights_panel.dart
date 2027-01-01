import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../app_controller.dart';
import '../core/activity.dart';
import '../core/focus_session.dart';
import '../core/weekly_insights.dart';
import 'appearance.dart';
import 'source_label.dart';

class WeeklyInsightsPanel extends StatefulWidget {
  const WeeklyInsightsPanel({
    super.key,
    required this.controller,
    this.deviceId,
    this.allDevices = false,
    this.otherDevices = false,
    this.deviceName = 'this device',
  });
  final AppController controller;

  /// The device to show; this device when null, unless [allDevices].
  final String? deviceId;
  final bool allDevices;

  /// Whether the account has devices besides this one.
  final bool otherDevices;

  /// Lowercase, as in "Today on all devices".
  final String deviceName;
  @override
  State<WeeklyInsightsPanel> createState() => _WeeklyInsightsPanelState();
}

class _WeeklyInsightsPanelState extends State<WeeklyInsightsPanel> {
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  Timer? _timer;
  int _generation = 0;
  bool _loading = true;
  String? _error;
  String _requestedScope = '';
  List<UsageInterval>? _rows;
  DateTime? _snapshotAt;
  List<ActivityRule>? _projectedRules;
  List<StudyPeriod>? _projectedStudy;
  List<FocusSession>? _projectedFocus;
  WeeklyInsights? _report;
  int? _selectedDay;
  bool _showAllApps = false;

  String _scope(AppController c) =>
      '${c.deviceId}/${c.timezone}/${accountDay(c.now, c.location).$1}';

  String? get _device =>
      widget.allDevices ? null : widget.deviceId ?? widget.controller.deviceId;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_loading) _load();
    });
  }

  @override
  void didUpdateWidget(covariant WeeklyInsightsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _rows = null;
      _report = null;
      _selectedDay = null;
    }
    if (oldWidget.controller != widget.controller ||
        _requestedScope != _scope(widget.controller)) {
      _load();
    } else if (oldWidget.deviceId != widget.deviceId ||
        oldWidget.allDevices != widget.allDevices) {
      _projectedRules = null;
      _selectedDay = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    ++_generation;
    super.dispose();
  }

  Future<void> _load() async {
    final c = widget.controller;
    final generation = ++_generation;
    _requestedScope = _scope(c);
    final at = c.now;
    final local = tz.TZDateTime.from(at, c.location);
    final start = tz.TZDateTime(
      c.location,
      local.year,
      local.month,
      local.day - 6,
    ).toUtc();
    setState(() {
      _loading = true;
      if (_report == null) _error = null;
    });
    try {
      final rows = await c.store.usage(from: start);
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = rows;
        _snapshotAt = at;
        _projectedRules = null;
        _error = null;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(
          () => _error =
              'Could not load recorded insights. Grindset tries again every minute.',
        );
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  String _usageLabel(Duration value) =>
      value > Duration.zero && value < const Duration(minutes: 1)
      ? '<1 min'
      : durationLabel(value);

  String _deviceHeading() {
    final name = widget.deviceName;
    if (name.isEmpty) return 'This device';
    return '${name[0].toUpperCase()}${name.substring(1)}';
  }

  void _showAbout(BuildContext context, AppController c) {
    final updated = _snapshotAt == null
        ? null
        : TimeOfDay.fromDateTime(
            tz.TZDateTime.from(_snapshotAt!, c.location),
          ).format(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('About weekly insights'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Last 7 local calendar days in ${c.timezone}.'),
              const SizedBox(height: 10),
              const Text(
                'Days without recorded activity show — instead of zero. '
                'Screen time merges overlapping apps and sites; per-app totals can overlap.',
              ),
              const SizedBox(height: 10),
              Text(
                widget.allDevices
                    ? 'Limit indicators apply your current daily limits to the last 7 days.'
                    : 'Limit indicators apply your current daily limits to ${widget.deviceName} alone; other devices share those budgets.',
              ),
              if (updated != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Updated $updated · refreshes every minute.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _card({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(20),
  }) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );

  Widget _statCard({
    required String label,
    required String value,
    String? detail,
    Color? valueColor,
  }) {
    final colors = Theme.of(context).colorScheme;
    return _card(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(color: valueColor),
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryGrid(WeeklyInsights report, bool hasLimits) {
    final colors = Theme.of(context).colorScheme;
    final avg = report.recordedDays == 0
        ? null
        : Duration(
            milliseconds: report.total.inMilliseconds ~/ report.recordedDays,
          );
    final focusedDays = report.days
        .where((d) => d.focused > Duration.zero)
        .length;
    final ruleShare = report.total > Duration.zero
        ? (report.matched.inMilliseconds * 100 / report.total.inMilliseconds)
              .round()
        : null;
    final cards = <Widget>[
      _statCard(
        label: 'Screen time',
        value: report.recordedDays == 0 ? '—' : _usageLabel(report.total),
        detail: avg == null
            ? 'No data yet'
            : '${_usageLabel(avg)}/day · ${report.recordedDays}/7 days',
      ),
      _statCard(
        label: widget.otherDevices && !widget.allDevices
            ? 'Focused on all devices'
            : 'Focused',
        value: _usageLabel(report.focused),
        valueColor: report.focused > Duration.zero ? colors.primary : null,
        detail: focusedDays == 0
            ? 'No sessions yet'
            : '$focusedDays ${focusedDays == 1 ? 'day' : 'days'} focused',
      ),
      _statCard(
        label: 'Rule apps',
        value: report.recordedDays == 0 ? '—' : _usageLabel(report.matched),
        detail: ruleShare == null
            ? 'No data yet'
            : '$ruleShare% of screen time',
      ),
      if (hasLimits)
        _statCard(
          label: 'Limits reached',
          value: report.recordedDays == 0
              ? '—'
              : '${report.budgetDays} of ${report.recordedDays}',
          valueColor: report.budgetDays > 0 ? colors.error : null,
          detail: report.recordedDays == 0
              ? 'No data yet'
              : 'recorded ${report.recordedDays == 1 ? 'day' : 'days'}',
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final width = constraints.maxWidth;
        final columns = width >= 700 * scale
            ? cards.length
            : width >= 340 * scale
            ? 2
            : 1;
        const gap = 12.0;
        final rows = <Widget>[];
        for (var i = 0; i < cards.length; i += columns) {
          final slice = cards.sublist(i, math.min(i + columns, cards.length));
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = 0; j < slice.length; j++) ...[
                    if (j > 0) const SizedBox(width: gap),
                    Expanded(child: slice[j]),
                  ],
                  for (var j = slice.length; j < columns; j++) ...[
                    const SizedBox(width: gap),
                    const Expanded(child: SizedBox.shrink()),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: gap),
              rows[i],
            ],
          ],
        );
      },
    );
  }

  int _activeDayIndex(WeeklyInsights report) {
    final chosen = _selectedDay;
    if (chosen != null && chosen >= 0 && chosen < report.days.length) {
      return chosen;
    }
    for (var i = report.days.length - 1; i >= 0; i--) {
      if (report.days[i].hasRecords || report.days[i].focused > Duration.zero) {
        return i;
      }
    }
    return report.days.length - 1;
  }

  Widget _dailyChart(WeeklyInsights report) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selectedIndex = _activeDayIndex(report);
    final selected = report.days[selectedIndex];
    var peakMs = 0;
    for (final day in report.days) {
      peakMs = math.max(peakMs, day.usage.inMilliseconds);
      peakMs = math.max(peakMs, day.focused.inMilliseconds);
    }
    final hasAnyFocus = report.focused > Duration.zero;
    final hasAnyLimitHit = report.days.any((d) => d.budgetsReached.isNotEmpty);
    final screenBarColor = colors.onSurface.withValues(alpha: dark ? .30 : .22);
    final selectedScreenBarColor = colors.onSurface.withValues(
      alpha: dark ? .62 : .55,
    );

    Widget legendDot(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      ],
    );

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Daily activity',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  legendDot(selectedScreenBarColor, 'Screen'),
                  if (hasAnyFocus) legendDot(colors.primary, 'Focus'),
                  if (hasAnyLimitHit) legendDot(colors.error, 'Limit reached'),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 124,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < report.days.length; i++)
                  _dayColumn(
                    index: i,
                    day: report.days[i],
                    peakMs: peakMs,
                    selected: i == selectedIndex,
                    showFocusBar: hasAnyFocus,
                    barColor: i == selectedIndex
                        ? selectedScreenBarColor
                        : screenBarColor,
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < report.days.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _selectedDay = i),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _weekdays[report.days[i].date.weekday - 1],
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: i == selectedIndex
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i == selectedIndex
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: report.days[i].budgetsReached.isNotEmpty
                                ? colors.error
                                : Colors.transparent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            key: const ValueKey('weekly-day-detail'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      MaterialLocalizations.of(
                        context,
                      ).formatShortDate(selected.date),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      selected.hasRecords
                          ? '${_usageLabel(selected.usage)} screen time'
                          : 'Not recorded',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (selected.focused > Duration.zero)
                      Text(
                        '${_usageLabel(selected.focused)} focused',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.primary,
                        ),
                      ),
                  ],
                ),
                if (selected.budgetsReached.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final name in selected.budgetsReached)
                        _limitBadge(
                          name,
                          selected.budgetOverruns
                              .where((o) => o.name == name)
                              .firstOrNull
                              ?.excess,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayColumn({
    required int index,
    required RecordedDay day,
    required int peakMs,
    required bool selected,
    required bool showFocusBar,
    required Color barColor,
  }) {
    final colors = Theme.of(context).colorScheme;
    final dateLabel = MaterialLocalizations.of(
      context,
    ).formatShortDate(day.date);
    final hasAny = day.hasRecords || day.focused > Duration.zero;
    double heightFor(Duration value) {
      if (peakMs <= 0 || value <= Duration.zero) return 0;
      return math.max(6.0, (value.inMilliseconds / peakMs) * 112.0);
    }

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label:
            '$dateLabel, ${day.hasRecords ? _usageLabel(day.usage) : 'Not recorded'}'
            '${day.focused > Duration.zero ? ', ${_usageLabel(day.focused)} focused' : ''}',
        child: InkWell(
          key: ValueKey('weekly-day-$index'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _selectedDay = index),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            alignment: Alignment.bottomCenter,
            decoration: selected
                ? BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: .45,
                    ),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(8),
                    ),
                  )
                : null,
            child: !hasAny
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '—',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          constraints: const BoxConstraints(maxWidth: 16),
                          height: heightFor(day.usage),
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(5),
                            ),
                          ),
                        ),
                      ),
                      if (showFocusBar && day.focused > Duration.zero) ...[
                        const SizedBox(width: 3),
                        Flexible(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            constraints: const BoxConstraints(maxWidth: 16),
                            height: heightFor(day.focused),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _limitBadge(String name, Duration? excess) {
    final colors = Theme.of(context).colorScheme;
    final text = excess != null && excess > Duration.zero
        ? '$name · ${_usageLabel(excess)} over limit'
        : '$name · limit reached';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.error.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: colors.error,
        ),
      ),
    );
  }

  Widget _topSourcesCard(AppController c, WeeklyInsights report) {
    final colors = Theme.of(context).colorScheme;
    final visible = _showAllApps
        ? report.topSources
        : report.topSources.take(5).toList();
    final longest = report.topSources.isEmpty
        ? Duration.zero
        : report.topSources.first.duration;

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'Top apps & sites',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (report.topSources.length > 5)
                TextButton(
                  onPressed: () => setState(() => _showAllApps = !_showAllApps),
                  child: Text(
                    _showAllApps
                        ? 'Show less'
                        : 'Show all (${report.topSources.length})',
                  ),
                ),
            ],
          ),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'No recorded apps in the last 7 days.',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            )
          else ...[
            const SizedBox(height: 8),
            for (final (i, item) in visible.indexed) ...[
              if (i > 0) const SizedBox(height: 14),
              _sourceRow(c, item, longest),
            ],
          ],
        ],
      ),
    );
  }

  Widget _sourceRow(
    AppController c,
    ({String source, Duration duration}) item,
    Duration longest,
  ) {
    final colors = Theme.of(context).colorScheme;
    final name = displayName(c, item.source);
    return Row(
      children: [
        SourceIcon(
          controller: c,
          sources: [item.source],
          name: name,
          size: 32,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    Text(
                      _usageLabel(item.duration),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: longest == Duration.zero
                      ? 0
                      : item.duration.inMicroseconds / longest.inMicroseconds,
                  minHeight: 4,
                  backgroundColor: colors.surfaceContainerHighest,
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final colors = Theme.of(context).colorScheme;
    if (_rows != null &&
        (!identical(_projectedRules, c.rules) ||
            !identical(_projectedStudy, c.studyPeriods) ||
            !identical(_projectedFocus, c.history))) {
      _report = WeeklyInsights(
        intervals: _rows!,
        rules: c.rules,
        deviceId: _device,
        now: _snapshotAt!,
        location: c.location,
        study: c.studyPeriods,
        focus: c.history,
      );
      _projectedRules = c.rules;
      _projectedStudy = c.studyPeriods;
      _projectedFocus = c.history;
    }
    final report = _report;
    if (report != null && report.topSources.isNotEmpty) {
      c.requestAppDetails(report.topSources.map((e) => e.source));
    }
    final hasLimits = c.rules.any((r) => r.dailyMinutes != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${_deviceHeading()} · Last 7 days',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            ),
            IconButton(
              tooltip: 'About weekly insights',
              onPressed: () => _showAbout(context, c),
              icon: const Icon(Icons.info_outline_rounded, size: 20),
            ),
            IconButton(
              tooltip: 'Refresh weekly insights',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ],
        ),
        if (_loading && report == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!, style: TextStyle(color: colors.error)),
          ),
        if (report != null) ...[
          const SizedBox(height: 8),
          _summaryGrid(report, hasLimits),
          const SizedBox(height: 16),
          _dailyChart(report),
          const SizedBox(height: 16),
          _topSourcesCard(c, report),
        ],
      ],
    );
  }
}
