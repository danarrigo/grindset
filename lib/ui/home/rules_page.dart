part of '../../app.dart';

extension _RulesPage on _HomeState {
  Widget _rules() {
    final saved = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your rules', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        if (c.rules.isEmpty)
          _empty('No rules yet', 'Pick a suggested app or add your own.')
        else
          _savedRules(),
      ],
    );
    final starters = RuleStarters(
      rules: c.rules,
      collapsed: c.rules.isNotEmpty,
      onSelected: (preset) => _editRule(preset: preset),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Rules',
          subtitle: 'Limit apps and websites on all your devices.',
          action: TextButton.icon(
            onPressed: () => _editRule(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add rule'),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _editFocusHours,
              icon: const Icon(Icons.schedule_rounded, size: 18),
              label: Text(
                c.focusHours.isEmpty ? 'Lock hours' : 'Lock hours: on',
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _showFocusProfiles(),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(
                MediaQuery.sizeOf(context).width < 480
                    ? 'Profiles'
                    : 'Focus profiles',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (c.nearLimits.isNotEmpty) ...[
          _notice(c.nearLimits.map((warning) => warning.message).join('\n')),
          const SizedBox(height: 16),
        ],
        if (!c.trackingEnabled) ...[
          _notice(
            'Rules only work while tracking is on. Turn it on in Settings.',
          ),
          const SizedBox(height: 20),
        ],
        if (c.tracker.isAndroid && !c.androidBlockingEnabled) ...[
          _notice('To block apps, finish app blocking setup in Settings.'),
          const SizedBox(height: 20),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                820 *
                    math.max(
                      1,
                      MediaQuery.textScalerOf(context).scale(14) / 14,
                    );
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: saved),
                      const SizedBox(width: 24),
                      Expanded(flex: 2, child: starters),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (c.rules.isNotEmpty) ...[
                        saved,
                        const SizedBox(height: 24),
                      ],
                      starters,
                    ],
                  );
          },
        ),
      ],
    );
  }

  Widget _savedRules() {
    return _Section(
      child: Column(
        children: [
          for (var i = 0; i < c.rules.length; i++) ...[
            if (i > 0) const Divider(indent: 18, endIndent: 18),
            _ruleCard(c.rules[i]),
            if (missingDesktopSources(c.rules[i].sources).isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: ValueKey('desktop-coverage-${c.rules[i].id}'),
                    onPressed: () => _editRule(
                      opened: c.rules[i],
                      rule: ActivityRule.fromJson({
                        ...c.rules[i].toJson(),
                        'sources': {
                          ...c.rules[i].sources,
                          ...missingDesktopSources(c.rules[i].sources),
                        }.toList(),
                      }),
                    ),
                    icon: const Icon(Icons.desktop_windows_outlined, size: 18),
                    label: const Text('Add desktop coverage'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _ruleCard(ActivityRule rule) {
    c.requestAppDetails(rule.sources);
    // What the rule does, in the editor's words. The daily limit has its own
    // bar below, so it is only named here when nothing else blocks.
    final summary = [
      if (rule.focusBlock) 'Blocked while you focus',
      for (final window in rule.schedules.take(2))
        'Blocked ${scheduleSummary(context, window)}',
      if (rule.schedules.length > 2) '+${rule.schedules.length - 2} more times',
      if (!rule.blocks)
        c.earnedTimeEnabled && rule.gatesEarnedTime
            ? 'Opens only on earned time'
            : 'Tracked only, never blocked',
    ].join(' · ');
    return InkWell(
      onTap: () => _editRule(rule: rule),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 6, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SourceIcon(
                  controller: c,
                  sources: rule.sources.toList(),
                  name: rule.name,
                  size: 36,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rule.name,
                        style: Theme.of(context).textTheme.bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (summary.isNotEmpty)
                        Text(
                          summary,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Options for ${rule.name}',
                  icon: const Icon(Icons.more_horiz_rounded, size: 21),
                  onSelected: (value) {
                    if (value == 'edit') {
                      _editRule(rule: rule);
                    } else {
                      _deleteRule(rule);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            if (rule.minutesOn(c.now, c.location) case final limit?)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: _budgetBar(c.ruleUsage(rule), limit),
              ),
          ],
        ),
      ),
    );
  }

  Widget _budgetBar(Duration used, int limitMinutes) {
    final limit = Duration(minutes: limitMinutes);
    final over = used >= limit;
    final color = over ? colors.error : colors.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: limit == Duration.zero
                  ? 1
                  : (used.inSeconds / limit.inSeconds).clamp(0, 1),
              minHeight: 6,
              backgroundColor: colors.surfaceContainerHighest,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            over
                ? 'Daily limit reached · ${durationLabel(used)} of ${durationLabel(limit)}'
                : '${durationLabel(Duration(minutes: limit.inMinutes - used.inMinutes))} left today',
            style: TextStyle(
              fontSize: 13,
              color: over ? colors.error : colors.onSurfaceVariant,
              fontWeight: over ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}
