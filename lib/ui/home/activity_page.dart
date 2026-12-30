part of '../../app.dart';

extension _ActivityPage on _HomeState {
  Widget _activity() {
    final remote =
        widget.cloud?.devices.where((d) => d['id'] != c.deviceId).toList() ??
        [];
    // A device that left the account falls back to all devices.
    if (_activityDevice != null &&
        _activityDevice != c.deviceId &&
        !remote.any((d) => d['id'] == _activityDevice)) {
      _activityDevice = null;
    }
    final device = remote.isEmpty ? c.deviceId : _activityDevice;
    final deviceName = device == null
        ? 'all devices'
        : device == c.deviceId
        ? (c.deviceName ?? 'this device')
        : remote.firstWhere((d) => d['id'] == device)['label'] as String;
    final header = <Widget>[
      _heading(
        'Activity',
        subtitle: switch (_activityView) {
          _ActivityView.today => 'Today on $deviceName',
          _ActivityView.calendar => 'Your day on $deviceName',
          _ActivityView.week => 'This week on $deviceName',
        },
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (view, label) in const [
            (_ActivityView.today, 'Today'),
            (_ActivityView.calendar, 'Calendar'),
            (_ActivityView.week, 'Weekly insights'),
          ])
            ChoiceChip(
              label: Text(label),
              selected: _activityView == view,
              onSelected: (_) => _update(() => _activityView = view),
            ),
        ],
      ),
      if (remote.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, label) in [
              (null, 'All devices'),
              (c.deviceId, c.deviceName ?? 'This device'),
              for (final d in remote)
                (
                  d['id'] as String,
                  (d['label'] as String).replaceFirst(RegExp(r' device$'), ''),
                ),
            ])
              ChoiceChip(
                key: ValueKey('activity-device-${id ?? 'all'}'),
                label: Text(label),
                selected: _activityDevice == id,
                onSelected: (_) => _update(() => _activityDevice = id),
              ),
          ],
        ),
      ],
      const SizedBox(height: 20),
    ];
    if (_activityView == _ActivityView.calendar) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header,
          DayCalendar(controller: c, deviceId: device),
        ],
      );
    }
    if (_activityView == _ActivityView.week) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header,
          WeeklyInsightsPanel(
            controller: c,
            deviceId: device,
            allDevices: device == null,
            otherDevices: remote.isNotEmpty,
            deviceName: deviceName,
          ),
        ],
      );
    }
    final from = accountDay(c.now, c.location).$1;
    final shown = c.usage.where((i) => device == null || i.deviceId == device);
    // Across devices, an app and its website (YouTube and youtube.com) are one
    // row, counted once while both are open.
    final groups = <String, Set<String>>{};
    for (final i in shown) {
      final key = device == null
          ? serviceFor(i.source)?.name ?? i.source
          : primarySource(i.source);
      (groups[key] ??= {}).add(i.source);
    }
    final totals =
        [
            for (final MapEntry(:key, value: sources) in groups.entries)
              (
                source: sources.first,
                sources: sources,
                name: sources.length > 1
                    ? serviceFor(sources.first)?.name ?? key
                    : null,
                used: combinedUsage(
                  shown.where((i) => sources.contains(i.source)),
                  from: from,
                  until: c.now,
                ),
              ),
          ].where((t) => t.used > Duration.zero).toList()
          ..sort((a, b) => b.used.compareTo(a.used));
    c.requestAppDetails(groups.values.expand((s) => s).toSet());
    final longest = totals.isEmpty ? Duration.zero : totals.first.used;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...header,
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, (label, value)) in [
                ('Screen time', combinedUsage(shown, from: from, until: c.now)),
                ('Focused', c.focusedToday),
              ].indexed) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(
                  child: _Section(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            durationLabel(value),
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Unlock reasons are kept on the device they were given on.
        if (c.unlocksToday.isNotEmpty &&
            (device == null || device == c.deviceId))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              key: const ValueKey('unlocks-today'),
              'Unlocked ${c.unlocksToday.length == 1 ? 'once' : '${c.unlocksToday.length} times'} today: '
              '${c.unlocksToday.reversed.map((u) => u.reason).join(', ')}',
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
          ),
        if (totals.isEmpty)
          _empty(
            'No activity yet',
            c.trackingEnabled || (device != null && device != c.deviceId)
                ? 'Apps and websites show up here once they are used.'
                : 'Enable tracking to see time spent in foreground apps.',
          ),
        Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          defaultColumnWidth: const IntrinsicColumnWidth(),
          columnWidths: const {0: FlexColumnWidth()},
          children: [
            for (final item in totals) _activityRow(item, longest, device),
          ],
        ),
      ],
    );
  }

  TableRow _activityRow(
    ({String source, Set<String> sources, String? name, Duration used}) item,
    Duration longest,
    String? device,
  ) {
    // On a phone, buttons beside the name leave it no room.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final style = narrow ? _HomeState._phoneRowAction : _HomeState._rowAction;
    final name = item.name ?? displayName(c, item.source);
    final time = Text(
      durationLabel(item.used),
      style: Theme.of(context).textTheme.bodyMedium,
    );
    final sessions =
        (device == null || device == c.deviceId) &&
            c.studySessions(item.sources).isNotEmpty
        ? Tooltip(
            message: 'Sessions in $name today',
            child: TextButton(
              key: ValueKey('study-sessions-${item.source}'),
              style: style,
              onPressed: () => _studySessions(item.sources.toList(), name),
              child: const Text('Sessions'),
            ),
          )
        : null;
    final rule = c.rules
        .where(
          (rule) => rule.sources.any(
            (source) => item.sources.any((s) => matchesSource(source, s)),
          ),
        )
        .firstOrNull;
    final limitable = {
      ...?serviceFor(item.source)?.sources,
      ...item.sources,
    }.where(blockableSource).toSet();
    final limit = rule != null
        ? Tooltip(
            message: 'Edit ${rule.name}',
            child: TextButton(
              style: style,
              onPressed: () => _editRule(rule: rule),
              child: const Text('Edit'),
            ),
          )
        : limitable.isNotEmpty
        ? Tooltip(
            message: 'Limit ${displayName(c, item.source)}',
            child: TextButton(
              style: style,
              onPressed: () => _editRule(
                preset: RulePreset(
                  serviceFor(item.source)?.name ?? displayName(c, item.source),
                  limitable,
                ),
              ),
              child: const Text('Limit'),
            ),
          )
        : null;
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: narrow ? 0 : 12),
      child: Row(
        children: [
          SourceIcon(
            controller: c,
            sources: item.sources.toList(),
            name: name,
            size: 36,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (narrow) const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                    if (!narrow) ...[const SizedBox(width: 12), time],
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: longest == Duration.zero
                        ? 0
                        : item.used.inMicroseconds / longest.inMicroseconds,
                    minHeight: 4,
                    backgroundColor: colors.surfaceContainerHighest,
                    color: colors.primary,
                  ),
                ),
                if (narrow)
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: time,
                      ),
                      // Shifted by the buttons' own padding, so their text
                      // ends where the bar does.
                      if (sessions != null || limit != null)
                        Transform.translate(
                          offset: const Offset(10, 0),
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            children: [?sessions, ?limit],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return TableRow(
      children: [
        row,
        if (!narrow)
          for (final action in [sessions, limit])
            action == null
                ? const SizedBox()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 0, 12),
                    child: action,
                  ),
      ],
    );
  }

  /// Today's sessions on this device in [sources], each to mark as study
  /// afterwards or to undo.
  Future<void> _studySessions(List<String> sources, String name) =>
      showDialog<void>(
        context: context,
        builder: (context) => ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final sessions = c.studySessions(sources);
            final quiet = TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            );
            return AlertDialog(
              scrollable: true,
              title: Text('$name today'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    "On this device. Mark a session as study so it doesn't count.",
                    style: quiet,
                  ),
                  const SizedBox(height: 8),
                  for (final (i, session) in sessions.indexed)
                    Padding(
                      key: ValueKey('study-session-$i'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_time(session.start)} – ${_time(session.end)}',
                                ),
                                Text(
                                  session.used < const Duration(minutes: 1)
                                      ? 'Under 1 min'
                                      : durationLabel(session.used),
                                  style: quiet,
                                ),
                              ],
                            ),
                          ),
                          if (session.studied)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Text(
                                'Studied',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            )
                          else
                            TextButton(
                              onPressed: () => _run(
                                () => c.markStudy(
                                  session.source,
                                  session.start,
                                  session.end,
                                ),
                              ),
                              child: const Text('Mark as study'),
                            ),
                          if (session.studyIds.isNotEmpty)
                            TextButton(
                              onPressed: () =>
                                  _run(() => c.undoStudy(session.studyIds)),
                              child: const Text('Undo'),
                            ),
                        ],
                      ),
                    ),
                  if (sessions.isEmpty)
                    Text('No sessions today.', style: quiet),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        ),
      );
}
