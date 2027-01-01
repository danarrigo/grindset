import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/activity.dart';
import 'lock_week_grid.dart';
import 'schedule_editor.dart';
import 'schedule_summary.dart';

/// Lock hours as a calendar: set times when every rule that blocks while you
/// focus is on, as if a focus session were running.
class LockHoursPage extends StatefulWidget {
  const LockHoursPage({
    super.key,
    required this.schedule,
    this.saved = const [],
    required this.location,
    required this.now,
    required this.focusRules,
    required this.onSave,
  });

  /// Empty while Lock hours are off.
  final LockSchedule schedule;

  /// The weekly blocks to offer when turning Lock hours back on.
  final List<ScheduleWindow> saved;
  final tz.Location location;
  final DateTime Function() now;

  /// Names of this device's rules that block while focusing.
  final List<String> focusRules;

  /// Saves the schedule, an empty one when turned off. Returns whether it was
  /// saved; the page then closes.
  final Future<bool> Function(LockSchedule schedule) onSave;

  @override
  State<LockHoursPage> createState() => _LockHoursPageState();
}

class _LockHoursPageState extends State<LockHoursPage> {
  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  late bool _on = widget.schedule.isOn(widget.now(), widget.location);
  late LockSchedule _draft = _on
      ? widget.schedule
      : LockSchedule(schedules: widget.saved);

  /// UTC midnight of the day picked; its week is shown.
  late DateTime _selected = _today;
  ScrollController? _scroll;
  Timer? _clock;
  String? _error;
  bool _saving = false;

  tz.TZDateTime get _now => tz.TZDateTime.from(widget.now(), widget.location);

  DateTime get _today {
    final now = _now;
    return DateTime.utc(now.year, now.month, now.day);
  }

  DateTime get _monday =>
      _selected.subtract(Duration(days: _selected.weekday - 1));

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    _scroll?.dispose();
    super.dispose();
  }

  void _change(LockSchedule next) {
    final error = next.schedules.length > LockSchedule.maxSchedules
        ? 'Choose up to ${LockSchedule.maxSchedules} weekly blocks.'
        : next.events.length > LockSchedule.maxEvents
        ? 'Choose up to ${LockSchedule.maxEvents} one-off blocks.'
        : next.skips.length > LockSchedule.maxSkips
        ? 'Change up to ${LockSchedule.maxSkips} single dates of weekly blocks.'
        : null;
    setState(() {
      _error = error;
      if (error == null) _draft = next;
    });
  }

  /// Whether a one-off block there would already have ended.
  bool _over(LockEvent event) {
    final now = _now;
    final end = parseDateKey(event.date)!.add(
      Duration(
        minutes:
            event.endMinute + (event.endMinute < event.startMinute ? 1440 : 0),
      ),
    );
    return !end.isAfter(
      DateTime.utc(now.year, now.month, now.day, now.hour, now.minute),
    );
  }

  Future<LockEdit?> _edit(LockSlot slot, {LockOccurrence? block}) {
    final editor = LockBlockEditor(
      slot: slot,
      block: block,
      today: _today,
      isOver: _over,
    );
    if (MediaQuery.sizeOf(context).width < 640) {
      return showModalBottomSheet<LockEdit>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (_) => SingleChildScrollView(child: editor),
      );
    }
    return showDialog<LockEdit>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SingleChildScrollView(child: editor),
        ),
      ),
    );
  }

  Future<void> _create(LockSlot slot) async {
    final edit = await _edit(slot);
    if (edit == null || !mounted) return;
    _change(
      edit.window != null
          ? _draft.withWindow(edit.window!)
          : _draft.withEvent(edit.event!),
    );
  }

  Future<void> _add() async {
    if (!_on) setState(() => _on = true);
    final now = _now;
    final start = _selected == _today ? math.min(now.hour + 1, 22) * 60 : 540;
    await _create((day: _selected, startMinute: start, endMinute: start + 60));
  }

  /// Whether to change [window] every week, or null when cancelled.
  Future<bool?> _everyWeek(ScheduleWindow window, {bool delete = false}) =>
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            delete ? 'Delete this weekly block?' : 'Change this weekly block?',
          ),
          content: Text('It repeats ${scheduleSummary(context, window)}.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('This day only'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Every week'),
            ),
          ],
        ),
      );

  Future<void> _open(LockOccurrence block) async {
    final edit = await _edit((
      day: block.day,
      startMinute: block.startMinute,
      endMinute: block.endMinute,
    ), block: block);
    if (edit == null || !mounted) return;
    final window = block.window;
    if (window == null) {
      final next = _draft.changeOnce(block, edit.event);
      return _change(
        edit.window == null ? next : next.withWindow(edit.window!),
      );
    }
    final next = edit.window;
    if (next != null) {
      final sameDays =
          next.weekdays.length == window.weekdays.length &&
          next.weekdays.containsAll(window.weekdays);
      if (!sameDays) return _change(_draft.changeWeekly(window, next));
      if (next.startMinute == window.startMinute &&
          next.endMinute == window.endMinute) {
        return;
      }
    }
    final everyWeek = await _everyWeek(window, delete: edit.delete);
    if (everyWeek == null || !mounted) return;
    if (everyWeek) {
      final changed = _draft.changeWeekly(window, next);
      return _change(
        edit.event == null ? changed : changed.withEvent(edit.event!),
      );
    }
    _changeOnce(
      block,
      next == null
          ? edit.event
          : LockEvent(
              date: dateKey(block.day),
              startMinute: next.startMinute,
              endMinute: next.endMinute,
            ),
    );
  }

  void _changeOnce(LockOccurrence block, LockEvent? event) {
    if (event != null && _over(event)) {
      setState(() => _error = 'That time is already over.');
      return;
    }
    _change(_draft.changeOnce(block, event));
  }

  Future<void> _move(LockOccurrence block, LockSlot slot) async {
    final event = LockEvent(
      date: dateKey(slot.day),
      startMinute: slot.startMinute,
      endMinute: slot.endMinute,
    );
    final window = block.window;
    if (window == null) return _changeOnce(block, event);
    final everyWeek = await _everyWeek(window);
    if (everyWeek == null || !mounted) return;
    if (!everyWeek) return _changeOnce(block, event);
    final days = {...window.weekdays}
      ..remove(block.day.weekday)
      ..add(slot.day.weekday);
    _change(
      _draft.changeWeekly(
        window,
        ScheduleWindow(
          weekdays: days.toList()..sort(),
          startMinute: slot.startMinute,
          endMinute: slot.endMinute,
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_on && !_draft.isOn(widget.now(), widget.location)) {
      setState(() => _error = 'Add a block first, or turn Lock hours off.');
      return;
    }
    setState(() => _saving = true);
    final saved = await widget.onSave(_on ? _draft : LockSchedule());
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) Navigator.pop(context);
  }

  /// Opens at the first block in view, or the morning.
  ScrollController _scrollFor(List<DateTime> days, double hourHeight) =>
      _scroll ??= ScrollController(
        initialScrollOffset: () {
          final starts = [
            for (final day in days)
              for (final block in _draft.startingOn(day)) block.startMinute,
          ];
          final first = starts.isEmpty ? 7 * 60 : starts.reduce(math.min);
          return math.max(0.0, (first - 30) / 60 * hourHeight);
        }(),
      );

  String _rangeLabel(MaterialLocalizations words) {
    final first = _monday;
    final last = first.add(const Duration(days: 6));
    final from = words.formatShortMonthDay(first);
    return first.year != last.year
        ? '$from, ${first.year} – ${words.formatShortMonthDay(last)}, ${last.year}'
        : first.month != last.month
        ? '$from – ${words.formatShortMonthDay(last)}, ${last.year}'
        : '$from – ${last.day}, ${last.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth / scale;
            final wide = width >= 640;
            final count = wide
                ? 7
                : width >= 340
                ? 3
                : 1;
            final first = wide
                ? 0
                : (_selected.weekday - 1 - count ~/ 2).clamp(0, 7 - count);
            final days = [
              for (var i = 0; i < count; i++)
                _monday.add(Duration(days: first + i)),
            ];
            final hourHeight = 52 * scale;
            final gutter = 52 * scale;
            final side = wide ? 24.0 : 12.0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _topBar(theme, wide),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: _coverage(theme),
                ),
                if (_error != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(side + 2, 8, side, 0),
                    child: Text(_error!, style: TextStyle(color: colors.error)),
                  ),
                const SizedBox(height: 8),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: wide
                      ? _wideToolbar(theme)
                      : _phoneToolbar(theme, days),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    margin: EdgeInsets.fromLTRB(
                      wide ? 24 : 0,
                      0,
                      wide ? 24 : 0,
                      wide ? 20 : 0,
                    ),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: wide ? BorderRadius.circular(14) : null,
                      border: wide
                          ? Border.all(color: colors.outlineVariant)
                          : Border(
                              top: BorderSide(color: colors.outlineVariant),
                            ),
                    ),
                    child: Stack(
                      children: [
                        ExcludeFocus(
                          excluding: !_on,
                          child: IgnorePointer(
                            ignoring: !_on,
                            child: Opacity(
                              opacity: _on ? 1 : .35,
                              child: Column(
                                children: [
                                  _dayHeader(theme, days, gutter),
                                  const Divider(),
                                  Expanded(
                                    child: SingleChildScrollView(
                                      key: const ValueKey('lock-scroll'),
                                      controller: _scrollFor(days, hourHeight),
                                      child: LockWeekGrid(
                                        schedule: _draft,
                                        days: days,
                                        now: _now,
                                        hourHeight: hourHeight,
                                        gutter: gutter,
                                        onCreate: _create,
                                        onOpen: _open,
                                        onMove: _move,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (!_on) Center(child: _offCard(theme)),
                        if (_on && _draft.isEmpty)
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 16,
                            child: IgnorePointer(
                              child: Text(
                                'Tap a time, or use Add block.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _topBar(ThemeData theme, bool wide) => Padding(
    padding: EdgeInsets.fromLTRB(wide ? 12 : 4, 8, wide ? 24 : 12, 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lock hours',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
              Text(
                'Times use ${widget.location.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        ExcludeSemantics(
          child: Text(_on ? 'On' : 'Off', style: theme.textTheme.bodySmall),
        ),
        const SizedBox(width: 4),
        Semantics(
          label: 'Use Lock hours',
          child: Switch(
            value: _on,
            onChanged: (value) => setState(() {
              _on = value;
              _error = null;
            }),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    ),
  );

  Widget _coverage(ThemeData theme) {
    final colors = theme.colorScheme;
    final rules = widget.focusRules;
    final none = rules.isEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            none ? Icons.warning_amber_rounded : Icons.lock_outline_rounded,
            size: 18,
            color: none ? colors.tertiary : colors.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              none
                  ? 'No rule blocks while you focus yet. Turn on "While I\'m focusing" in a rule to use Lock hours.'
                  : rules.length <= 3
                  ? 'Blocks ${_list(rules)}.'
                  : 'Blocks ${rules.take(2).join(', ')} and ${rules.length - 2} more rules.',
              key: const ValueKey('focus-hours-rules'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: none ? colors.tertiary : colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _week(int weeks) => IconButton(
    tooltip: weeks < 0 ? 'Previous week' : 'Next week',
    icon: Icon(
      weeks < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
    ),
    onPressed: () =>
        setState(() => _selected = _selected.add(Duration(days: 7 * weeks))),
  );

  Widget get _todayButton => OutlinedButton(
    onPressed: () => setState(() => _selected = _today),
    child: const Text('Today'),
  );

  Widget get _addButton => TextButton.icon(
    onPressed: _add,
    icon: const Icon(Icons.add_rounded, size: 18),
    label: const Text('Add block'),
  );

  Widget _label(ThemeData theme) => Text(
    _rangeLabel(MaterialLocalizations.of(context)),
    key: const ValueKey('lock-range'),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
  );

  Widget _wideToolbar(ThemeData theme) => Row(
    children: [
      _week(-1),
      _todayButton,
      _week(1),
      const SizedBox(width: 12),
      Expanded(child: _label(theme)),
      _addButton,
    ],
  );

  Widget _phoneToolbar(ThemeData theme, List<DateTime> shown) => Column(
    children: [
      Row(
        children: [
          const SizedBox(width: 4),
          Expanded(child: _label(theme)),
          _todayButton,
          _addButton,
        ],
      ),
      Row(
        children: [
          _week(-1),
          for (var i = 0; i < 7; i++)
            Expanded(
              child: _stripDay(theme, _monday.add(Duration(days: i)), shown),
            ),
          _week(1),
        ],
      ),
    ],
  );

  Widget _stripDay(ThemeData theme, DateTime day, List<DateTime> shown) {
    final colors = theme.colorScheme;
    final selected = day == _selected;
    return Semantics(
      button: true,
      selected: selected,
      label: MaterialLocalizations.of(context).formatMediumDate(day),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('lock-day-${dateKey(day)}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _selected = day),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: shown.contains(day) ? colors.surfaceContainerHighest : null,
          ),
          child: Column(
            children: [
              Text(
                _dayNames[day.weekday - 1][0],
                style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
              ),
              Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: day == _today ? colors.primary : colors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayHeader(ThemeData theme, List<DateTime> days, double gutter) {
    final colors = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(left: gutter, top: 6, bottom: 6),
      child: Row(
        children: [
          for (final day in days)
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _dayNames[day.weekday - 1],
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(width: 4),
                  Container(
                    key: day == _today ? const ValueKey('lock-today') : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: day == _today
                        ? BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(12),
                          )
                        : null,
                    child: Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: day == _today
                            ? colors.onPrimary
                            : colors.onSurface,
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

  Widget _offCard(ThemeData theme) {
    final dated = _draft.events.isNotEmpty || _draft.skips.isNotEmpty;
    return Container(
      margin: const EdgeInsets.all(24),
      padding: const EdgeInsets.all(20),
      constraints: const BoxConstraints(maxWidth: 340),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_open_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text('Lock hours are off', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              _draft.schedules.isEmpty
                  ? 'Turn them on to lock apps at set times, with no timer.'
                  : 'Your weekly blocks are kept for when you turn them back on.${dated ? ' One-off blocks and changes to single dates are removed when you save.' : ''}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => setState(() => _on = true),
              child: const Text('Turn on'),
            ),
          ],
        ),
      ),
    );
  }
}

String _list(List<String> names) => names.length == 1
    ? names.single
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

/// What [LockBlockEditor] returns: the block as it should be, or [delete].
class LockEdit {
  const LockEdit.weekly(ScheduleWindow this.window)
    : event = null,
      delete = false;
  const LockEdit.once(LockEvent this.event) : window = null, delete = false;
  const LockEdit.delete() : window = null, event = null, delete = true;
  final ScheduleWindow? window;
  final LockEvent? event;
  final bool delete;
}

/// The days or date and the times of one block.
class LockBlockEditor extends StatefulWidget {
  const LockBlockEditor({
    super.key,
    required this.slot,
    this.block,
    required this.today,
    required this.isOver,
  });
  final LockSlot slot;

  /// The block being edited, or null for a new one.
  final LockOccurrence? block;
  final DateTime today;
  final bool Function(LockEvent event) isOver;

  @override
  State<LockBlockEditor> createState() => _LockBlockEditorState();
}

class _LockBlockEditorState extends State<LockBlockEditor> {
  late bool _weekly = widget.block?.event == null;
  late DateTime _date = widget.slot.day;
  late final _draft = ScheduleDraft(
    ScheduleWindow(
      weekdays: widget.block?.window?.weekdays ?? {widget.slot.day.weekday},
      startMinute: widget.slot.startMinute,
      endMinute: widget.slot.endMinute,
    ),
  );
  String? _error;

  void _changed() => setState(() => _error = null);

  Future<void> _pickDate() async {
    // Date pickers use local dates; only the calendar date matters here.
    DateTime plain(DateTime day) => DateTime(day.year, day.month, day.day);
    final first = _date.isBefore(widget.today) ? _date : widget.today;
    final picked = await showDatePicker(
      context: context,
      initialDate: plain(_date),
      firstDate: plain(first),
      lastDate: DateTime(math.max(widget.today.year, _date.year) + 2, 12, 31),
    );
    if (picked == null || !mounted) return;
    _date = DateTime.utc(picked.year, picked.month, picked.day);
    _changed();
  }

  void _done() {
    try {
      if (_weekly) {
        final window = _draft.save();
        Navigator.pop(
          context,
          LockEdit.weekly(
            ScheduleWindow(
              weekdays: window.weekdays.toList()..sort(),
              startMinute: window.startMinute,
              endMinute: window.endMinute,
            ),
          ),
        );
        return;
      }
      final event = LockEvent(
        date: dateKey(_date),
        startMinute: _draft.from.hour * 60 + _draft.from.minute,
        endMinute: _draft.until.hour * 60 + _draft.until.minute,
      );
      if (widget.isOver(event)) {
        throw ArgumentError('That time is already over.');
      }
      Navigator.pop(context, LockEdit.once(event));
    } on ArgumentError catch (error) {
      setState(() => _error = error.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = MaterialLocalizations.of(context).formatMediumDate(_date);
    final nextDay =
        _draft.until.hour * 60 + _draft.until.minute <
        _draft.from.hour * 60 + _draft.from.minute;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.block == null ? 'New block' : 'Edit block',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              choiceChip(
                context,
                label: 'Repeats weekly',
                selected: _weekly,
                onSelected: (_) {
                  _weekly = true;
                  _changed();
                },
              ),
              choiceChip(
                context,
                label: 'One-off on $date',
                selected: !_weekly,
                onSelected: (_) {
                  _weekly = false;
                  _changed();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_weekly)
            WeekdayChips(days: _draft.days, onChanged: _changed)
          else
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_rounded, size: 18),
              label: const Text('Change date'),
            ),
          const SizedBox(height: 8),
          ScheduleTimes(draft: _draft, onChanged: _changed),
          if (nextDay)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Ends the next day.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              if (widget.block != null)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () =>
                      Navigator.pop(context, const LockEdit.delete()),
                  child: const Text('Delete'),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _done,
                child: Text(widget.block == null ? 'Add' : 'Done'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
