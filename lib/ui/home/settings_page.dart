part of '../../app.dart';

extension _SettingsPage on _HomeState {
  Widget _settings() {
    final tracking = c.trackingEnabled || !c.tracker.supported;
    final browser = c.tracker.isWindows && c.browserBridge != null;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _heading('Settings'),
            _Section(
              padding: const EdgeInsets.all(20),
              child: TrackingHealthPanel(
                controller: c,
                onTracking: _busy || !c.tracker.supported
                    ? null
                    : _enableTracking,
                onBrowser:
                    c.tracker.isWindows && c.browserBridge?.isListening == true
                    ? _pairBrowser
                    : null,
                onAppBlocking: c.tracker.isAndroid
                    ? _enableAndroidBlocking
                    : null,
                onInstantBlocking: c.tracker.isAndroid
                    ? _enableInstantBlocking
                    : null,
                onRules: () => _update(() => _page = 2),
                onStartup: _busy || widget.enableStartup == null
                    ? null
                    : () => _run(widget.enableStartup!),
              ),
            ),
            // While tracking is off, the setup checklist above covers
            // turning it on.
            if (tracking || browser)
              _settingsCard('Tracking', [
                if (tracking)
                  _settingRow(
                    'Activity tracking',
                    !c.tracker.supported
                        ? 'Tracking needs Windows or Android.'
                        : !c.trackingEnabled
                        ? 'Off. Nothing is recorded.'
                        : !c.accessGranted
                        ? 'Waiting for permission.'
                        : c.tracker.isAndroid && !c.backgroundTrackingRunning
                        ? 'Stopped. Turn it on again to resume.'
                        : 'On. Grindset records which app is open and for how long, never your screen, what you type, or page contents.',
                    control: Wrap(
                      spacing: 8,
                      children: [
                        if (c.trackingEnabled)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() => c.disableTracking()),
                            child: const Text('Stop tracking'),
                          ),
                        OutlinedButton(
                          onPressed: _busy || !c.tracker.supported
                              ? null
                              : _enableTracking,
                          child: Text(
                            c.trackingEnabled
                                ? 'Permissions'
                                : 'Turn on tracking',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (browser)
                  _settingRow(
                    'Browser extension',
                    'Websites are tracked and blocked without it. With it, a blocked site in Chrome, Edge or Firefox shows a block page instead of its tab closing. Only the site name is shared, never full addresses or page titles.',
                    notice: _oldExtensionWarning(),
                    action: _oldExtensionWarning() == null
                        ? null
                        : TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _busy ? null : () => _run(_openRelease),
                            icon: const Icon(
                              Icons.open_in_browser_rounded,
                              size: 18,
                            ),
                            label: Text('Open release ${c.appVersion}'),
                          ),
                    control: Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  c.requireEarnedUnlocked(
                                    'disconnect the browser extension',
                                  );
                                  await c.browserBridge!.disconnect();
                                }),
                          child: const Text('Disconnect'),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : _pairBrowser,
                          child: const Text('Pair'),
                        ),
                      ],
                    ),
                  ),
              ]),
            _settingsCard('Blocking', [
              _switchRow(
                'Strict mode',
                c.strictLock != null
                    ? 'Locked ${c.strictLock}. Until then rules can only get stricter.'
                    : c.earnedLock != null
                    ? 'Locked ${c.earnedLock}. Until you earn more, earned time and blocking rules can only get stricter.'
                    : 'Once a block starts, you can\'t end it early or loosen rules until it ends. On all your devices.',
                value: c.strictMode,
                onChanged: _busy || c.strictLock != null || c.earnedLock != null
                    ? null
                    : (value) => value
                          ? _turnOnStrictMode()
                          : _run(() => c.setStrictMode(false)),
              ),
              Column(
                key: const ValueKey('earned-time'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _switchRow(
                    'Earned time',
                    c.earnedTimeEnabled
                        ? 'Apps in your blocking rules open only on minutes you earn by focusing: every ${c.focusPerEarnedMinute} focused min ${c.focusPerEarnedMinute == 1 ? 'earns' : 'earn'} 1 min. Resets at midnight. On all your devices.'
                        : 'Off. Apps in your rules follow only their own limits and times. On all your devices.',
                    value: c.earnedTimeEnabled,
                    onChanged: _busy
                        ? null
                        : (value) => _run(
                            () => c.setEarnedTime(
                              enabled: value,
                              focusMinutes: c.focusPerEarnedMinute,
                            ),
                          ),
                    action: c.earnedTimeEnabled
                        ? TextButton(
                            key: const ValueKey('earned-rate'),
                            onPressed: _busy ? null : _chooseEarnedRate,
                            child: Text(
                              'Change rate · ${c.focusPerEarnedMinute} min',
                            ),
                          )
                        : null,
                  ),
                  if (_studySwitchLine() case final line?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        line,
                        key: const ValueKey('study-switch-line'),
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
              _settingRow(
                'Pause before unlocking',
                'Without strict mode: before ending early, loosening a rule or taking a break while blocking is on or no earned time is left, say why and wait. On this device.',
                below: SegmentedButton<int>(
                  key: const ValueKey('unlock-pause'),
                  showSelectedIcon: false,
                  segments: [
                    for (final seconds in AppController.unlockPauses)
                      ButtonSegment(
                        value: seconds,
                        label: Text(
                          seconds == 0
                              ? 'Off'
                              : seconds < 60
                              ? '$seconds sec'
                              : '${seconds ~/ 60} min',
                        ),
                      ),
                  ],
                  selected: {c.unlockPause},
                  onSelectionChanged: _busy
                      ? null
                      : (value) => _run(() => c.setUnlockPause(value.single)),
                ),
              ),
            ]),
            _settingsCard('Notifications', [
              _switchRow(
                'Budget warnings',
                'A heads-up once a day when an app reaches 80% of its daily limit.',
                value: c.budgetWarningsEnabled,
                onChanged: _busy
                    ? null
                    : (value) => _run(() => c.setBudgetWarningsEnabled(value)),
                notice: c.budgetWarningsNotice,
              ),
              _switchRow(
                'Before an app is blocked',
                "A notice 2 minutes before the app or site you're using gets blocked. On this device.",
                value: c.blockWarningsEnabled,
                onChanged: _busy
                    ? null
                    : (value) => _run(() => c.setBlockWarningsEnabled(value)),
              ),
              if (c.completionAlerts != null)
                _switchRow(
                  'Timer notifications',
                  'Notify me when a focus or break timer ends.',
                  value: c.completionAlertsEnabled,
                  onChanged: _busy
                      ? null
                      : (value) =>
                            _run(() => c.setCompletionAlertsEnabled(value)),
                  notice: c.completionAlertsNotice,
                  action: c.completionAlertsEnabled
                      ? TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  () => c.setCompletionAlertsEnabled(true),
                                ),
                          child: const Text('Notification permission'),
                        )
                      : null,
                ),
            ]),
            _settingsCard('General', [
              _settingRow(
                'Appearance',
                'Follow the system, or always light or dark.',
                control: SizedBox(
                  width: 300,
                  child: SegmentedButton<ThemeMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                    ],
                    selected: {c.themeMode},
                    onSelectionChanged: (value) =>
                        _run(() => c.setThemeMode(value.single)),
                  ),
                ),
              ),
              _settingRow(
                'Timezone',
                'Daily limits reset at midnight here. Schedules use it too.',
                control: _TimezoneMenu(
                  key: ValueKey('${c.timezone}:$_timezoneMenuKey'),
                  timezone: c.timezone,
                  onSelected: (zone) async {
                    await _run(() => c.setTimezone(zone));
                    if (mounted && c.timezone != zone) {
                      _update(() => _timezoneMenuKey++);
                    }
                  },
                ),
              ),
              _switchRow(
                'Breaks between sessions',
                'After a focus session, offer a break. Turn it off to only focus.',
                value: c.breaksBetweenSessions,
                onChanged: _busy
                    ? null
                    : (value) => _run(() => c.setBreaksBetweenSessions(value)),
              ),
            ]),
            const SizedBox(height: 16),
            _Section(
              padding: const EdgeInsets.all(20),
              child: CloudPanel(
                controller: c,
                cloud: widget.cloud,
                onChanged: () => _update(() {}),
                resetDevice: widget.resetDevice == null ? null : _performReset,
              ),
            ),
            _settingsCard('Data on this device', [
              _settingRow(
                'Keep a copy',
                'A copy of your history and rules. To switch accounts, export first, then reset.',
                control: OutlinedButton.icon(
                  onPressed: _busy || widget.exportData == null
                      ? null
                      : _exportData,
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('Export data'),
                ),
              ),
              _settingRow(
                'Start over',
                'Erase everything Grindset keeps on this device.',
                control: OutlinedButton(
                  onPressed: _busy || widget.resetDevice == null
                      ? null
                      : _resetDevice,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.error,
                    side: BorderSide(color: colors.error.withValues(alpha: .5)),
                  ),
                  child: const Text('Reset this device'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            const _Section(padding: EdgeInsets.all(20), child: UpdatesPanel()),
            const SizedBox(height: 24),
            _notice(
              'Blocking helps you keep your own rules. It is not a lock: you can always turn it off, and your phone or PC may stop Grindset in the background.',
            ),
          ],
        ),
      ),
    );
  }

  /// Says which paired browsers run an extension older than this app.
  String? _oldExtensionWarning() {
    final version = c.appVersion;
    if (version == null) return null;
    final old = c.browserBridge?.extensionsOlderThan(version) ?? const [];
    if (old.isEmpty) return null;
    const names = {'chrome': 'Chrome', 'edge': 'Edge', 'firefox': 'Firefox'};
    final which = {
      for (final extension in old)
        extension.version == null
            ? 'A paired browser runs an older extension than Grindset $version.'
            : 'The ${names[extension.browser] ?? 'paired browser'} extension is ${extension.version}, older than Grindset $version.',
    }.join(' ');
    return '$which Replace its folder with the one from the release, then reload it in the browser.';
  }

  Future<void> _openRelease() async {
    final url = AppRelease(version: c.appVersion!, notes: '').page;
    if (!await widget.openLink(url)) {
      throw 'Could not open your browser. Open $url';
    }
  }

  Future<void> _turnOnStrictMode() async {
    final now = c.blockingNow != null
        ? '\n\nBlocking is on ${c.blockingNow}, so strict mode locks right away.'
        : c.outOfEarnedTime
        ? '\n\nNo earned time is left, so earned time and blocking rules lock right away.'
        : '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Turn on strict mode?'),
        content: Text(
          'While a focus session runs or is paused, during Lock hours, or once a limit or set time blocks, '
          'you can\'t end the session early, loosen or delete rules, or turn strict mode off. '
          '${c.earnedTimeEnabled ? 'With no earned time left, earned time and blocking rules can only get stricter. ' : ''}'
          'On all your devices.$now',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('strict-mode-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Turn on'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _run(() => c.setStrictMode(true));
  }

  Future<void> _explainEarned() async {
    final rate = c.focusPerEarnedMinute;
    final settings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('How earned time works'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (title, text) in [
                (
                  'Earn by focusing',
                  'Every $rate focused min ${rate == 1 ? 'earns' : 'earn'} 1 min. Unused minutes reset at midnight.',
                ),
                (
                  'Spend in your rule apps',
                  "Apps and sites in a rule that blocks something open only while you have minutes left. Time in them on any of your devices uses them up. The rule's own limit still applies.",
                ),
                if (c.breaksOffered)
                  (
                    'Breaks',
                    'A 15-minute break lifts limits and Lock hours, but rule apps still need earned minutes.',
                  ),
                if (c.askAi != null)
                  (
                    'Asking AI',
                    'If you really need a blocked app, explain why on its block screen. Time the AI gives is free.',
                  ),
              ]) ...[
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(text),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Change in Settings'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
    if (settings == true && mounted) _update(() => _page = 4);
  }

  Future<void> _chooseEarnedRate() async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (_) => DurationDialog(
        initialMinutes: c.focusPerEarnedMinute,
        title: 'Earned time rate',
        label: 'Focused minutes to earn 1 minute',
        max: AppController.maxFocusPerEarnedMinute,
        action: 'Save',
      ),
    );
    if (minutes == null || !mounted) return;
    await _run(() => c.setEarnedTime(enabled: true, focusMinutes: minutes));
  }

  /// How to use the study switch here, while tracking is on.
  String? _studySwitchLine() {
    if (!c.trackingEnabled) return null;
    if (c.tracker.isAndroid) {
      return "Study switch: tap Studying on the Grindset notification so study time doesn't count.";
    }
    if (!c.tracker.isWindows) return null;
    return c.studyHotkeyRegistered
        ? "Study switch: press ${AppController.studyShortcut}, or use the tray menu, so study time in YouTube and other rule apps doesn't count."
        : "Study switch: ${AppController.studyShortcut} is in use by another app, so use the tray menu to keep study time in YouTube and other rule apps from counting.";
  }

  /// A titled group of settings, one row each, with lines between them.
  Widget _settingsCard(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: _Section(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) Divider(height: 1, color: colors.outlineVariant),
            row,
          ],
        ],
      ),
    ),
  );

  /// One setting: its name and what it does, its control beside them when
  /// there is room, and [below] under them.
  Widget _settingRow(
    String title,
    String description, {
    Widget? control,
    Widget? below,
    String? notice,
    Widget? action,
    bool small = false,
  }) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: colors.onSurfaceVariant,
          ),
        ),
        if (notice != null) ...[
          const SizedBox(height: 6),
          Text(
            notice,
            style: TextStyle(fontSize: 13, height: 1.5, color: colors.error),
          ),
        ],
        if (action != null) ...[
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerLeft, child: action),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // A small control such as a switch always fits beside.
          final beside =
              control != null &&
              (small ||
                  constraints.maxWidth >=
                      560 * MediaQuery.textScalerOf(context).scale(14) / 14);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (beside)
                Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: 24),
                    control,
                  ],
                )
              else ...[
                text,
                if (control != null) ...[
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerLeft, child: control),
                ],
              ],
              if (below != null) ...[const SizedBox(height: 14), below],
            ],
          );
        },
      ),
    );
  }

  /// A setting that is on or off; the whole row toggles it.
  Widget _switchRow(
    String title,
    String description, {
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? notice,
    Widget? action,
  }) {
    final toggle = onChanged == null ? null : () => onChanged(!value);
    if (action == null) {
      return MergeSemantics(
        child: InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(8),
          child: _settingRow(
            title,
            description,
            notice: notice,
            control: Switch(value: value, onChanged: onChanged),
            small: true,
          ),
        ),
      );
    }
    return InkWell(
      onTap: toggle,
      borderRadius: BorderRadius.circular(8),
      excludeFromSemantics: true,
      child: _settingRow(
        title,
        description,
        notice: notice,
        action: action,
        control: Semantics(
          label: title,
          child: Switch(value: value, onChanged: onChanged),
        ),
        small: true,
      ),
    );
  }
}

/// Builds its menu once: an open [DropdownMenu] scrolls back to its highlight
/// each time it gets a new widget, and the app rebuilds every second. Give it
/// a new key to show another timezone.
class _TimezoneMenu extends StatefulWidget {
  const _TimezoneMenu({
    super.key,
    required this.timezone,
    required this.onSelected,
  });
  final String timezone;
  final ValueChanged<String> onSelected;

  @override
  State<_TimezoneMenu> createState() => _TimezoneMenuState();
}

class _TimezoneMenuState extends State<_TimezoneMenu> {
  late final _menu = DropdownMenu<String>(
    width: 300,
    initialSelection: widget.timezone,
    enableFilter: true,
    requestFocusOnTap: true,
    menuHeight: 280,
    dropdownMenuEntries: [
      for (final zone in tz.timeZoneDatabase.locations.keys.toList()..sort())
        DropdownMenuEntry(value: zone, label: zone),
    ],
    onSelected: (zone) {
      if (zone != null) widget.onSelected(zone);
    },
  );

  @override
  Widget build(BuildContext context) => _menu;
}
