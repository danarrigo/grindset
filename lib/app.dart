import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timezone/timezone.dart' as tz;

import 'app_controller.dart';
import 'core/activity.dart';
import 'core/focus_session.dart';
import 'core/rule_presets.dart';
import 'core/service_catalog.dart';
import 'data/cloud_sync.dart';
import 'platform/app_links.dart';
import 'platform/app_updates.dart';
import 'ui/appearance.dart';
import 'ui/block_screen.dart';
import 'ui/cloud_panel.dart';
import 'ui/duration_dialog.dart';
import 'ui/desktop_shell.dart';
import 'ui/breathing_screen.dart';
import 'ui/focus_screen.dart';
import 'ui/onboarding.dart';
import 'ui/schedule_summary.dart';
import 'ui/source_label.dart';
import 'platform/windows_apps.dart';
import 'ui/rule_editor.dart';
import 'ui/rule_starters.dart';
import 'ui/updates_panel.dart';
import 'ui/tracking_health_panel.dart';
import 'ui/focus_hours_dialog.dart';
import 'ui/focus_profiles_panel.dart';
import 'ui/weekly_insights_panel.dart';
import 'ui/unlock_pause_dialog.dart';

class GrindsetApp extends StatelessWidget {
  const GrindsetApp({
    super.key,
    required this.controller,
    this.cloud,
    this.startupWarning,
    this.enableStartup,
    this.exportData,
    this.resetDevice,
    this.themeMode,
    this.changes,
    this.openLink = openInBrowser,
  });
  final AppController controller;
  final CloudSync? cloud;
  final String? startupWarning;
  final Future<void> Function()? enableStartup;
  final Future<bool> Function()? exportData;
  final Future<void> Function()? resetDevice;

  /// Overrides the device's Appearance setting (screenshots and tests).
  final ThemeMode? themeMode;

  /// When to rebuild, if not on every change of [controller] and [cloud]:
  /// on Windows, only while the window can be seen.
  final Listenable? changes;

  /// Opens an address in the browser.
  final Future<bool> Function(Uri) openLink;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changes ?? controller,
    builder: (context, _) => MaterialApp(
      title: 'Grindset',
      debugShowCheckedModeBanner: false,
      theme: grindsetTheme(Brightness.light),
      darkTheme: grindsetTheme(Brightness.dark),
      themeMode: themeMode ?? controller.themeMode,
      home: _Home(
        controller: controller,
        cloud: cloud,
        startupWarning: startupWarning,
        enableStartup: enableStartup,
        exportData: exportData,
        resetDevice: resetDevice,
        changes: changes,
        openLink: openLink,
      ),
    ),
  );
}

class _Home extends StatefulWidget {
  const _Home({
    required this.controller,
    this.cloud,
    this.startupWarning,
    this.enableStartup,
    this.exportData,
    this.resetDevice,
    this.changes,
    required this.openLink,
  });
  final Future<bool> Function(Uri) openLink;
  final Listenable? changes;
  final AppController controller;
  final CloudSync? cloud;
  final String? startupWarning;
  final Future<void> Function()? enableStartup;
  final Future<bool> Function()? exportData;
  final Future<void> Function()? resetDevice;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  AppController get c => widget.controller;
  ColorScheme get colors => Theme.of(context).colorScheme;
  var _page = 0;
  var _minutes = 25;
  var _phase = SessionPhase.focus;
  bool _busy = false;
  bool _configuringNext = false;

  /// The finished session whose follow-up was already offered.
  String? _offeredAfter;
  bool _weeklyInsights = false;

  /// Activity's device filter: null for all devices, else a device id.
  String? _activityDevice;
  final _pageScroll = ScrollController();
  final _focusMenuKey = GlobalKey();
  static const _pages = ['Focus', 'Activity', 'Rules', 'Devices', 'Settings'];
  static const _icons = [
    Icons.timelapse_outlined,
    Icons.bar_chart_outlined,
    Icons.shield_outlined,
    Icons.devices_outlined,
    Icons.settings_outlined,
  ];
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void initState() {
    super.initState();
    _phase = c.session?.phase ?? SessionPhase.focus;
    _minutes = c.preferredMinutes(_phase);
  }

  @override
  void dispose() {
    _breathingTimer?.cancel();
    _pageScroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      try {
        await action();
      } on UnlockPauseNeeded catch (pause) {
        if (await _passUnlockPause(pause.what)) await action();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Shows the unlock pause for [what]. Returns whether it was passed.
  Future<bool> _passUnlockPause(
    String what, {
    bool takeBreak = false,
    String action = 'Continue',
  }) async {
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UnlockPauseDialog(
        what: what,
        seconds: c.unlockPause,
        because: c.blockingNow ?? 'right now',
        action: action,
      ),
    );
    if (reason == null || !mounted) return false;
    await c.recordUnlock(what, reason, takeBreak: takeBreak);
    return true;
  }

  /// Asks an AI for a few minutes in the blocked [source].
  Future<void> _askForPass(String source, {ThemeData? theme}) async {
    final name = displayName(c, source);
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Theme(
        data: theme ?? Theme.of(context),
        child: UnlockPauseDialog(
          what: 'open $name',
          // The AI is the check here; no wait on top of it.
          seconds: 0,
          because: c.blockedBecause(source),
          judge: (reason) => c.requestPass(source, name: name, reason: reason),
          opened: (minutes) {
            final until = c.passUntil(source);
            return (
              title: '$name is open',
              detail:
                  'For $minutes min'
                  '${until == null ? '' : ', until ${TimeOfDay.fromDateTime(tz.TZDateTime.from(until, c.location)).format(context)}'}.',
              action: c.tracker.isAndroid && source.startsWith('android:')
                  ? 'Open $name'
                  : 'Done',
            );
          },
        ),
      ),
    );
    if (reason == null || !mounted) return;
    if (c.tracker.isAndroid && source.startsWith('android:')) {
      try {
        await c.tracker.openAndroidApp(source);
      } catch (_) {
        // It stays open to the pass; the person can open it themselves.
      }
    }
  }

  Future<void> _enableTracking() async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Turn on activity tracking?'),
        content: SingleChildScrollView(
          child: Text(
            'Grindset records which app is open and for how long, so your limits and focus rules can work. '
            'It never sees your screen, what you type, or page contents. History stays on this device unless you sign in to sync.\n\n'
            '${c.tracker.isAndroid
                ? 'Next, Android asks for two permissions: Usage access (find Grindset and turn it on) and notifications. A small notification stays while tracking runs; you can stop it from there.'
                : widget.enableStartup == null
                ? 'This preview does not change Windows sign-in startup.'
                : 'Grindset will start when you sign in to Windows and stay in the tray.'}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (allowed == true && mounted) {
      await _run(() async {
        await c.enableTracking();
        await widget.enableStartup?.call();
      });
    }
  }

  Future<void> _enableAndroidBlocking() async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Set up app blocking'),
        content: const SingleChildScrollView(
          child: Text(
            'When a rule applies, Grindset covers the app with a "restricted" screen. To do that, Android needs you to allow it to display over other apps.\n\n'
            'On the next screen, tap Grindset, then turn on "Allow display over other apps". Come back here when done.\n\n'
            'You can turn this off any time.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue to Settings'),
          ),
        ],
      ),
    );
    if (allowed == true && mounted) await _run(c.tracker.requestBlockingAccess);
  }

  /// Google Play requires this disclosure, with consent, before the user is
  /// sent to Accessibility settings.
  Future<void> _enableInstantBlocking() async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Turn on instant blocking?'),
        content: const SingleChildScrollView(
          child: Text(
            'Grindset uses Android\'s Accessibility service only to notice when you switch to another app, so an app blocked by your rules is covered the moment it opens instead of a second or two later.\n\n'
            'Grindset only learns the name of the app you opened. It does not read what is on your screen, what you type, or anything inside other apps, and nothing is sent anywhere because of this.\n\n'
            'On the next screen, tap Grindset instant blocking and turn it on. You can turn it off there any time; blocking keeps working, just a little slower.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Agree and continue'),
          ),
        ],
      ),
    );
    if (allowed == true && mounted) await _run(c.tracker.openInstantBlocking);
  }

  Future<void> _exportData() => _run(() async {
    final saved = await widget.exportData!();
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Private JSON archive saved.')),
      );
    }
  });

  Future<void> _resetDevice() async {
    if (c.strictLock != null) {
      return _run(() async => c.requireUnlocked('reset this device'));
    }
    if (c.needsUnlockPause && !await _passUnlockPause('reset this device')) {
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Reset this device?'),
        content: const Text(
          'This permanently clears local history, rules, saved offline edits and the account link on this device. '
          'Tracking and completion alerts stop, browsers disconnect, this device signs out, and Grindset closes.\n\n'
          'Cloud records and other devices are not deleted or signed out. Export your data first if you want to keep a copy.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset and close'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(_performReset);
  }

  Future<void> _performReset() async {
    // Block navigation while collectors, auth and SQLite are being drained.
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text('Resetting this device'),
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(
                child: Text('Stopping tracking and clearing local data...'),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      await widget.resetDevice!();
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      await dialog;
    }
  }

  void _pairBrowser() {
    final bridge = c.browserBridge;
    if (bridge == null) return;
    final code = bridge.beginPairing();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pair browser extension'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Install the Grindset extension in your browser, open its options and enter this code:',
            ),
            const SizedBox(height: 24),
            SelectableText(
              code,
              style: const TextStyle(
                fontSize: 32,
                letterSpacing: 6,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Expires in 5 minutes. The extension sends host identifiers and playback state only, never complete URLs or page titles.',
            ),
          ],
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

  // "Limit" and "Edit" share a width so usage bars line up.
  static final _rowAction = TextButton.styleFrom(
    minimumSize: const Size(72, 40),
  );

  Future<void> _editFocusHours() async {
    final windows = await showDialog<List<ScheduleWindow>>(
      context: context,
      builder: (_) => FocusHoursDialog(
        windows: c.focusHours,
        saved: c.focusHoursSaved,
        timezone: c.location.name,
        focusRules: [
          for (final rule in c.rules)
            if (rule.focusBlock) rule.name,
        ],
      ),
    );
    if (windows != null && mounted) {
      await _run(() => c.setFocusHours(windows));
    }
  }

  Future<void> _editRule({ActivityRule? rule, RulePreset? preset}) async {
    final baseRevision = rule == null ? 0 : c.ruleRevision(rule.id);
    final seen = {
      ...c.usage.map((i) => i.source),
      ...c.rules.expand((r) => r.sources),
    };
    c.requestAppDetails(seen);
    final recentUse = await c.recentUse();
    if (!mounted) return;
    final result = await showDialog<ActivityRule>(
      context: context,
      // Rebuilds as installed app names and icons arrive.
      builder: (_) => ListenableBuilder(
        listenable: c,
        builder: (_, _) => RuleEditor(
          rule: rule,
          preset: preset,
          timezone: c.location.name,
          earnedTime: c.earnedTimeEnabled,
          loadWindowsApps: c.tracker.isWindows ? WindowsApps.list : null,
          browseWindowsApp: c.tracker.isWindows ? WindowsApps.browse : null,
          labelFor: (source) => c.appDetails[source]?.label,
          recentUse: recentUse,
          loadInstalledApps: c.tracker.isAndroid
              ? () async => {
                  for (final MapEntry(:key, :value)
                      in (await c.tracker.androidInstalledApps()).entries)
                    'android:$key': value,
                }
              : null,
          iconFor: (sources, name, size) {
            c.requestAppDetails(sources);
            return ListenableBuilder(
              listenable: c,
              builder: (_, _) => SourceIcon(
                controller: c,
                sources: sources,
                name: name,
                size: size,
              ),
            );
          },
          sources: seen,
        ),
      ),
    );
    if (result != null && mounted) {
      await _run(() async {
        await c.saveRule(result, baseRevision: baseRevision);
        if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
      });
    }
  }

  Future<void> _deleteRule(ActivityRule rule) async {
    // Strict mode explains why instead of asking first.
    if (c.strictLock != null) return _run(() => c.deleteRule(rule.id));
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${rule.name}?'),
        content: const Text('Its restrictions will no longer apply.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _run(() => c.deleteRule(rule.id));
  }

  Future<void> _customDuration(BuildContext dialogContext) async {
    final result = await showDialog<int>(
      context: dialogContext,
      builder: (_) => DurationDialog(initialMinutes: _minutes),
    );
    if (result != null && mounted) {
      await _run(() async {
        await c.setPreferredMinutes(_phase, result);
        if (mounted) {
          setState(() {
            _minutes = result;
            _configuringNext = true;
          });
        }
      });
    }
  }

  Future<void> _endSession(BuildContext dialogContext) async {
    if (c.strictLock != null && c.session!.focusing(c.now)) {
      return _run(c.endSession);
    }
    // The pause asks for a reason instead of a plain confirmation.
    if (c.needsUnlockPause && c.session!.focusing(c.now)) {
      if (await _passUnlockPause(
        'end this focus session early',
        action: 'End session',
      )) {
        await _run(c.endSession);
      }
      return;
    }
    final yes = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: const Text('End this session?'),
        content: const Text(
          'Daily budgets and scheduled restrictions will stay active.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep going'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('End session'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _run(c.endSession);
  }

  String _time(DateTime instant) =>
      TimeOfDay.fromDateTime(tz.TZDateTime.from(instant, c.location))
          .format(context);

  bool get _desktopLayout =>
      !c.tracker.isAndroid && MediaQuery.sizeOf(context).width >= 840;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable:
        widget.changes ??
        Listenable.merge([c, if (widget.cloud != null) widget.cloud!]),
    builder: (context, _) {
      final asked = c.takePassRequest();
      if (asked != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _askForPass(asked);
        });
      }
      if (c.tracker.isWindows && c.blockedSource != null) {
        return Theme(
          data: grindsetTheme(Brightness.dark),
          child: Builder(
            builder: (context) => Scaffold(body: _blocked(context)),
          ),
        );
      }
      if (!c.onboarded) {
        return Onboarding(
          controller: c,
          onTracking: _enableTracking,
          onAppBlocking: c.tracker.isAndroid ? _enableAndroidBlocking : null,
          onInstantBlocking: c.tracker.isAndroid
              ? _enableInstantBlocking
              : null,
          onFocusHours: _editFocusHours,
          onBrowser: c.tracker.isWindows && c.browserBridge?.isListening == true
              ? _pairBrowser
              : null,
          onSignIn: widget.cloud == null
              ? null
              : () => _run(() async {
                  await c.finishOnboarding();
                  if (mounted) setState(() => _page = 4);
                }),
          onHaveAccount: widget.cloud == null ? null : _signInFromOnboarding,
          signedIn: widget.cloud?.client.auth.currentUser != null,
          onDone: () => _run(c.finishOnboarding),
        );
      }
      final desktop = _desktopLayout;
      final workspace = _page == 0 ? _focusHome() : _secondaryPages(desktop);
      if (!desktop) return workspace;
      return Theme(
        data: _page == 0 ? _focusTheme(context) : Theme.of(context),
        child: DesktopShell(
          selected: _page,
          onSelected: (page) => setState(() => _page = page),
          destinations: [
            for (var i = 0; i < _pages.length; i++)
              (label: _pages[i], icon: _icons[i]),
          ],
          attention: setupSteps(c).any((s) => s.broken) ? 4 : null,
          child: workspace,
        ),
      );
    },
  );

  /// The account panel from Settings, closing once signed in.
  Future<bool> _signInFromOnboarding() async {
    final auth = widget.cloud!.client.auth;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: CloudPanel(
              controller: c,
              cloud: widget.cloud,
              onChanged: () {
                if (auth.currentUser != null) Navigator.pop(dialogContext);
              },
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
    return auth.currentUser != null;
  }

  Widget _secondaryPages(bool desktop) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
            systemNavigationBarIconBrightness: dark
                ? Brightness.light
                : Brightness.dark,
          ),
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  if (!desktop) _toolbar(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final padding = desktop ? 32.0 : 20.0;
                        return SingleChildScrollView(
                          key: ValueKey('page-$_page'),
                          controller: _pageScroll,
                          primary: false,
                          padding: EdgeInsets.all(padding),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: math.max(
                                0,
                                constraints.maxHeight - padding * 2,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: desktop ? 1240 : 760,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (widget.startupWarning != null) ...[
                                        _notice(widget.startupWarning!),
                                        const SizedBox(height: 20),
                                      ],
                                      if (c.trackingError != null &&
                                          !c.tracker.isWindows) ...[
                                        _notice(c.trackingError!),
                                        const SizedBox(height: 20),
                                      ],
                                      switch (_page) {
                                        1 => _activity(),
                                        2 => _rules(),
                                        3 => _devices(),
                                        _ => _settings(),
                                      },
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              if (c.blockedSource != null)
                Positioned.fill(child: _blocked(context)),
            ],
          ),
        ),
        bottomNavigationBar: desktop ? null : _tabBar(context),
      ),
    );
  }

  Widget _tabBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CupertinoTabBar(
      currentIndex: _page,
      onTap: (index) => setState(() => _page = index),
      height: math.max(58.0, 46 + MediaQuery.textScalerOf(context).scale(12)),
      activeColor: colors.onSurface,
      inactiveColor: colors.onSurfaceVariant,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      border: Border(top: BorderSide(color: colors.outlineVariant, width: .5)),
      iconSize: 22,
      items: [
        for (var i = 0; i < _pages.length; i++)
          BottomNavigationBarItem(
            icon: Icon(_icons[i], key: ValueKey('nav-$i')),
            label: _pages[i],
          ),
      ],
    );
  }

  /// The app's theme with the Focus page's own background.
  ThemeData _focusTheme(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return grindsetTheme(brightness).copyWith(
      scaffoldBackgroundColor: brightness == Brightness.dark
          ? FocusPalette.dark.background
          : FocusPalette.light.background,
    );
  }

  Widget _focusHome() {
    final theme = _focusTheme(context);
    final dark = theme.brightness == Brightness.dark;
    return Theme(
      data: theme,
      child: CupertinoTheme(
        data: MaterialBasedCupertinoThemeData(materialTheme: theme),
        child: Builder(
          builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
            value:
                (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                    .copyWith(
                      statusBarColor: Colors.transparent,
                      systemNavigationBarColor: theme.scaffoldBackgroundColor,
                      systemNavigationBarIconBrightness: dark
                          ? Brightness.light
                          : Brightness.dark,
                    ),
            child: Scaffold(
              body: SafeArea(
                child: Stack(
                  children: [
                    _focus(context),
                    if (c.blockedSource != null)
                      Positioned.fill(child: _blocked(context)),
                  ],
                ),
              ),
              bottomNavigationBar: _desktopLayout ? null : _tabBar(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar() {
    final setup = setupSteps(c);
    final broken = setup.any((s) => s.broken);
    final ready = setup.isNotEmpty && setup.every((s) => s.done);
    final status = !c.tracker.supported
        ? 'Timer only'
        : broken
        ? 'Needs attention'
        : ready
        ? 'Tracking on'
        : 'Finish setup';
    final statusColor = broken
        ? colors.error
        : ready
        ? colors.primary
        : colors.onSurfaceVariant;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.outlineVariant, width: .5),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: SizedBox(
            height: 48,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Grindset',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.6,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Tooltip(
                      message: status,
                      child: TextButton.icon(
                        onPressed: () => setState(() => _page = 4),
                        icon: Icon(
                          broken
                              ? Icons.error_outline_rounded
                              : ready
                              ? Icons.circle
                              : Icons.circle_outlined,
                          size: broken ? 15 : 10,
                          color: statusColor,
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: broken
                              ? colors.error
                              : colors.onSurfaceVariant,
                        ),
                        label: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _focus(BuildContext context) {
    final active = c.session;
    final now = c.now;
    final running = active?.running(now) ?? false;
    final completed =
        active != null && !now.isBefore(active.end) && !_configuringNext;
    // After a finished focus, offer a break; after a break, offer focus. One
    // tap, never started automatically. A session ended early was stopped,
    // not finished (it is shorter than the length it started with), so the
    // same phase is offered again. Offered once, so the menu can change it.
    final finished =
        completed &&
        active.end.difference(active.start) >=
            Duration(minutes: c.preferredMinutes(active.phase));
    if (completed && _offeredAfter != active.id) {
      _offeredAfter = active.id;
      _phase = finished && active.phase == SessionPhase.focus
          ? SessionPhase.rest
          : SessionPhase.focus;
      _minutes = c.preferredMinutes(_phase);
    }
    final phase = running ? active!.phase : _phase;
    final setup = setupSteps(c);
    final setupDone = setup.where((s) => s.done).length;
    final nearLimits = c.nearLimits;
    void open(int page) => setState(() => _page = page);
    final notices = [
      if (c.onBreak)
        FocusNotice(
          'On a break until ${TimeOfDay.fromDateTime(tz.TZDateTime.from(c.breakUntil!, c.location)).format(context)}. ${c.earnedTimeEnabled ? 'Rule apps open only while earned time lasts. ' : ''}Tap to block again.',
          onTap: () => _run(c.endBreak),
          warning: false,
        ),
      for (final warning in nearLimits.take(2))
        FocusNotice(
          '${warning.name}: ${(warning.remaining.inSeconds / 60).ceil()} min left today',
          onTap: () => open(2),
        ),
      if (nearLimits.length > 2)
        FocusNotice(
          '${nearLimits.length - 2} more rules are near their daily limits.',
          onTap: () => open(2),
        ),
      if (widget.startupWarning != null) FocusNotice(widget.startupWarning!),
      // Windows shows tracking problems as a notification instead.
      if (c.trackingError != null && !c.tracker.isWindows)
        FocusNotice(c.trackingError!, onTap: () => open(4)),
    ];
    String clock(int minute) =>
        TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);
    final focusBlocks = c.rules.where((r) => r.focusBlock).length;
    final hoursEnd = c.focusHoursEnd;
    final hoursStart = c.focusHoursNextStart;
    // Lock hours lock apps on a schedule; focus is still a timer you start.
    final focusHours = hoursEnd != null
        ? FocusHoursBanner(
            active: true,
            title: 'Lock hours until ${clock(hoursEnd)}',
            detail: focusBlocks == 0
                ? 'No rules lock during Lock hours yet'
                : c.onBreak && !c.strictMode
                ? 'On a break'
                : '$focusBlocks ${focusBlocks == 1 ? 'rule is' : 'rules are'} locked now',
          )
        : hoursStart != null
        ? FocusHoursBanner(
            active: false,
            title: 'Lock hours start at ${clock(hoursStart)}',
          )
        : null;
    if (_breathingSince != null && !running) {
      return BreathingScreen(
        showBrand: !_desktopLayout,
        startedAt: _breathingSince!,
        now: () => c.now,
        duration: _calmMinute,
        onStartNow: _endBreathing,
        onCancel: _cancelBreathing,
      );
    }
    String at(DateTime time) =>
        TimeOfDay.fromDateTime(tz.TZDateTime.from(time, c.location))
            .format(context);
    double part(DateTime from, DateTime until) =>
        now.difference(from).inSeconds / until.difference(from).inSeconds;
    final shut = shutWhileFocusing(c);
    final dayStart = accountDay(now, c.location).$1;
    final sessionsToday = c.history
        .where(
          (s) =>
              s.phase == SessionPhase.focus &&
              s.start.isBefore(now) &&
              !s.start.isBefore(dayStart),
        )
        .length;
    final focused = c.focusedToday;
    return FocusScreen(
      showBrand: !_desktopLayout,
      menuButtonKey: _focusMenuKey,
      remaining: completed
          ? Duration(minutes: _minutes)
          : running
          ? active!.remaining(now)
          : Duration(minutes: _minutes),
      running: running,
      actionLabel: running
          ? phase == SessionPhase.rest
                ? 'End break'
                : 'End session'
          : phase == SessionPhase.focus
          ? 'Lock in'
          : 'Start break',
      minutes: running ? null : _minutes,
      durations: phase == SessionPhase.focus
          ? const [15, 25, 50, 90]
          : const [5, 10, 15, 30],
      onDuration: running || _busy
          ? null
          : (minutes) => _run(() async {
              await c.setPreferredMinutes(_phase, minutes);
              if (mounted) {
                setState(() {
                  _minutes = minutes;
                  _configuringNext = true;
                });
              }
            }),
      progress: running
          ? FocusProgress(
              part: part(active!.start, active.end),
              label: phase == SessionPhase.rest ? 'Break' : 'Focus session',
              detail: 'ends ${at(active.end)}',
            )
          : null,
      shut: phase == SessionPhase.rest
          ? null
          : shut.isEmpty
          ? TextButton(
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 48),
                textStyle: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => open(2),
              child: const Text('Choose what stays shut while you focus'),
            )
          : ShutPile(
              controller: c,
              items: shut,
              locked:
                  hoursEnd != null || (running && phase == SessionPhase.focus),
            ),
      today: focused == Duration.zero
          ? 'No focus yet'
          : '${durationLabel(focused)} focused · $sessionsToday '
                '${sessionsToday == 1 ? 'session' : 'sessions'}',
      earned: c.earnedBalance?.line,
      onEarned: _explainEarned,
      status: finished
          ? (active.phase == SessionPhase.focus ? 'Focus done' : 'Break over')
          : null,
      focusHours: focusHours,
      notices: notices,
      update: switch (c.updates?.available) {
        final release? => FocusUpdate(
          version: release.version,
          onDownload: () => _run(() => _downloadUpdate(release.version)),
          onDismiss: () => _run(c.updates!.dismiss),
        ),
        null => null,
      },
      setupLabel: setupDone == setup.length
          ? null
          : 'Finish setup · $setupDone of ${setup.length} done',
      onSetup: () => setState(() => _page = 4),
      onMenu: _busy ? null : () => _focusMenu(context, running: running),
      onAction: _busy
          ? null
          : running
          ? () => _endSession(context)
          : phase == SessionPhase.focus
          ? _beginBreathing
          : _start,
    );
  }

  Future<void> _downloadUpdate(String version) async {
    final updates = c.updates!;
    var opened = false;
    try {
      opened = await updates.download(version);
    } on PlatformException {
      // Reported below with the address to type.
    }
    if (!opened) {
      final url = updates.downloadUrl(AppRelease(version: version, notes: ''));
      throw 'Could not open your browser. Download manually: $url';
    }
  }

  /// A focus session first gets a calm minute (see [BreathingScreen]). It
  /// runs here, not in the screen, so it keeps going on other tabs.
  static const _calmMinute = Duration(seconds: 60);
  DateTime? _breathingSince;
  Timer? _breathingTimer;

  void _beginBreathing() {
    setState(() => _breathingSince = c.now);
    _breathingTimer = Timer(_calmMinute, _endBreathing);
  }

  void _cancelBreathing() {
    _breathingTimer?.cancel();
    setState(() => _breathingSince = null);
  }

  void _endBreathing() {
    _breathingTimer?.cancel();
    if (_breathingSince == null || !mounted) return;
    setState(() => _breathingSince = null);
    // A session started meanwhile (e.g. on another device) is left alone.
    if (!(c.session?.running(c.now) ?? false)) _start();
  }

  void _start() => _run(() async {
    await c.startSession(Duration(minutes: _minutes), _phase);
    if (mounted) setState(() => _configuringNext = false);
  });

  Future<void> _showFocusProfiles([BuildContext? presentation]) =>
      showDialog<void>(
        context: presentation ?? context,
        builder: (context) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FocusProfilesPanel(controller: c),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close profiles'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Future<void> _focusMenu(BuildContext context, {required bool running}) async {
    final theme = CupertinoTheme.of(context);
    const textStyle = TextStyle(fontFamily: 'Inter');
    // Nonnegative choices use the existing page indices.
    const duration = -1;
    const phase = -2;
    const profiles = -3;
    const takeBreak = -4;
    final canBreak =
        c.unlockPause > 0 &&
        !c.strictMode &&
        c.blockingNow != null &&
        !c.onBreak;
    final breakLabel =
        'Take a ${AppController.breakLength.inMinutes}-minute break';
    final choice = _desktopLayout
        ? await showMenu<int>(
            context: context,
            position: _desktopMenuPosition(context),
            items: [
              if (canBreak)
                PopupMenuItem(value: takeBreak, child: Text(breakLabel)),
              PopupMenuItem(
                value: profiles,
                child: Text(
                  'Focus profile · ${c.selectedFocusProfile?.name ?? 'Custom'}',
                ),
              ),
              PopupMenuItem(
                value: duration,
                enabled: !running,
                child: Text('Duration · $_minutes min'),
              ),
              PopupMenuItem(
                value: phase,
                enabled: !running,
                child: Text(
                  _phase == SessionPhase.focus
                      ? 'Switch to break · ${c.preferredMinutes(SessionPhase.rest)} min'
                      : 'Switch to focus',
                ),
              ),
            ],
          )
        : await showCupertinoModalPopup<int>(
            context: context,
            builder: (sheetContext) => CupertinoTheme(
              data: theme,
              child: CupertinoActionSheet(
                actions: [
                  if (canBreak)
                    CupertinoActionSheetAction(
                      onPressed: () => Navigator.pop(sheetContext, takeBreak),
                      child: Text(breakLabel, style: textStyle),
                    ),
                  CupertinoActionSheetAction(
                    onPressed: () => Navigator.pop(sheetContext, profiles),
                    child: const Text('Focus profiles', style: textStyle),
                  ),
                  if (!running) ...[
                    CupertinoActionSheetAction(
                      onPressed: () => Navigator.pop(sheetContext, duration),
                      child: Text('Duration · $_minutes min', style: textStyle),
                    ),
                    CupertinoActionSheetAction(
                      onPressed: () => Navigator.pop(sheetContext, phase),
                      child: Text(
                        _phase == SessionPhase.focus
                            ? 'Switch to break · ${c.preferredMinutes(SessionPhase.rest)} min'
                            : 'Switch to focus',
                        style: textStyle,
                      ),
                    ),
                  ],
                ],
                cancelButton: CupertinoActionSheetAction(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Cancel', style: textStyle),
                ),
              ),
            ),
          );
    if (!mounted || !context.mounted || choice == null) return;
    if (choice == takeBreak) {
      await _passUnlockPause(
        'take a ${AppController.breakLength.inMinutes}-minute break',
        takeBreak: true,
        action: 'Start break',
      );
    } else if (choice == profiles) {
      await _showFocusProfiles(context);
    } else if (choice == duration) {
      await _customDuration(context);
    } else if (choice == phase) {
      setState(() {
        _phase = _phase == SessionPhase.focus
            ? SessionPhase.rest
            : SessionPhase.focus;
        _minutes = c.preferredMinutes(_phase);
        _configuringNext = true;
      });
    } else {
      setState(() => _page = choice);
    }
  }

  RelativeRect _desktopMenuPosition(BuildContext context) {
    final button =
        _focusMenuKey.currentContext!.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    return RelativeRect.fromRect(
      button.localToGlobal(Offset.zero, ancestor: overlay) & button.size,
      Offset.zero & overlay.size,
    );
  }

  Widget _heading(String title, {String? subtitle, Widget? action}) => Padding(
    padding: const EdgeInsets.only(bottom: 26),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
            ),
            ?action,
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 10),
          Text(
            subtitle,
            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
          ),
        ],
      ],
    ),
  );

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
        ? 'this device'
        : remote.firstWhere((d) => d['id'] == device)['label'] as String;
    final header = <Widget>[
      _heading(
        'Activity',
        subtitle: _weeklyInsights
            ? 'This week on $deviceName'
            : 'Today on $deviceName',
      ),
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('Today'),
            selected: !_weeklyInsights,
            onSelected: (_) => setState(() => _weeklyInsights = false),
          ),
          ChoiceChip(
            label: const Text('Weekly insights'),
            selected: _weeklyInsights,
            onSelected: (_) => setState(() => _weeklyInsights = true),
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
              (c.deviceId, 'This device'),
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
                onSelected: (_) => setState(() => _activityDevice = id),
              ),
          ],
        ),
      ],
      const SizedBox(height: 20),
    ];
    if (_weeklyInsights) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header,
          WeeklyInsightsPanel(
            controller: c,
            deviceId: device,
            allDevices: device == null,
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
          : i.source;
      (groups[key] ??= {}).add(i.source);
    }
    final totals =
        [
            for (final MapEntry(:key, value: sources) in groups.entries)
              (
                source: sources.first,
                sources: sources,
                name: sources.length > 1 ? key : null,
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
        Row(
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
                      Text(
                        durationLabel(value),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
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
            'Enable tracking to see time spent in foreground apps.',
          ),
        for (final item in totals)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                SourceIcon(
                  controller: c,
                  sources: item.sources.toList(),
                  name: item.name ?? displayName(c, item.source),
                  size: 36,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.name ?? displayName(c, item.source),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            durationLabel(item.used),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: longest == Duration.zero
                              ? 0
                              : item.used.inSeconds / longest.inSeconds,
                          minHeight: 4,
                          backgroundColor: colors.surfaceContainerHighest,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.rules
                        .where(
                          (rule) => rule.sources.any(
                            (source) => item.sources.any(
                              (s) => matchesSource(source, s),
                            ),
                          ),
                        )
                        .firstOrNull
                    case final rule?)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Tooltip(
                      message: 'Edit ${rule.name}',
                      child: TextButton(
                        style: _rowAction,
                        onPressed: () => _editRule(rule: rule),
                        child: const Text('Edit'),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Tooltip(
                      message: 'Limit ${displayName(c, item.source)}',
                      child: TextButton(
                        style: _rowAction,
                        onPressed: () => _editRule(
                          preset: RulePreset(
                            serviceFor(item.source)?.name ??
                                displayName(c, item.source),
                            {
                              ...?serviceFor(item.source)?.sources,
                              ...item.sources,
                            },
                          ),
                        ),
                        child: const Text('Limit'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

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
      if (!rule.focusBlock &&
          rule.schedules.isEmpty &&
          rule.dailyMinutes == null)
        'Tracked only, never blocked',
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
            if (rule.dailyMinutes case final limit?)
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
                : '${durationLabel(Duration(minutes: limit.inMinutes - used.inMinutes))} left today · ${durationLabel(used)} of ${durationLabel(limit)}',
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

  Widget _devices() {
    final remote =
        widget.cloud?.devices.where((d) => d['id'] != c.deviceId).toList() ??
        [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Devices',
          subtitle: 'Confirmed usage only. Disconnected devices may have unsynced activity.',
        ),
        _Section(
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  c.tracker.isAndroid
                      ? Icons.phone_android_outlined
                      : Icons.desktop_windows_outlined,
                  size: 23,
                ),
                title: const Text('This device'),
                subtitle: Text(
                  c.tracker.isWindows
                      ? 'Windows'
                      : c.tracker.isAndroid
                      ? 'Android'
                      : 'Native tracking unavailable',
                ),
                trailing: Text(
                  durationLabel(c.deviceUsage(c.deviceId)),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              for (final device in remote) ...[
                const Divider(indent: 18, endIndent: 18),
                ListTile(
                  leading: const Icon(Icons.devices_outlined, size: 23),
                  title: Text(device['label'] as String),
                  subtitle: Text(
                    'Last contacted: ${_contactTime(device['last_seen_at'] as String?)}\nMay have unsynced activity.',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        durationLabel(c.deviceUsage(device['id'] as String)),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      PopupMenuButton<String>(
                        key: ValueKey('device-menu-${device['id']}'),
                        tooltip: 'Device options',
                        enabled: !_busy,
                        onSelected: (_) => _revokeDevice(device),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'remove',
                            child: Text('Remove from account'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (remote.isEmpty)
          _empty(
            'No other devices connected',
            'Sign in and sync usage on your other device to see it here.',
          ),
      ],
    );
  }

  Future<void> _revokeDevice(Map<String, dynamic> device) async {
    final cloud = widget.cloud;
    if (cloud == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${device['label']}?'),
        content: const Text(
          "It is signed out and stops syncing. Its recorded usage stays and still counts toward today's limits. Sign in on it again to add it back.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => cloud.revokeDevice(device['id'] as String));
  }

  String _contactTime(String? value) {
    final instant = value == null ? null : DateTime.tryParse(value);
    if (instant == null) return 'Unknown';
    final local = tz.TZDateTime.from(instant, c.location);
    return '${local.day} ${_months[local.month - 1]} at ${_time(instant)}';
  }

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
                onRules: () => setState(() => _page = 2),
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
                    'Pair Chrome, Edge or Firefox to track and block websites. Only the site name is shared, never full addresses or page titles.',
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
                              : () => _run(c.browserBridge!.disconnect),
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
                    ? 'Locked ${c.strictLock}. Until then rules can only get stricter, and Grindset keeps running.'
                    : 'While you focus, during Lock hours, or once a limit is reached: no ending early, loosening rules, or stopping Grindset. On all your devices.',
                value: c.strictMode,
                onChanged: _busy || c.strictLock != null
                    ? null
                    : (value) => _run(() => c.setStrictMode(value)),
              ),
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
              _settingRow(
                'Pause before unlocking',
                'Without strict mode: before ending early, loosening a rule or taking a break while blocking is on, say why and wait. On this device.',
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
                control: DropdownMenu<String>(
                  width: 300,
                  initialSelection: c.timezone,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  menuHeight: 280,
                  dropdownMenuEntries: [
                    for (final zone
                        in (tz.timeZoneDatabase.locations.keys.toList()
                          ..sort()))
                      DropdownMenuEntry(value: zone, label: zone),
                  ],
                  onSelected: (zone) {
                    if (zone != null) _run(() => c.setTimezone(zone));
                  },
                ),
              ),
            ]),
            const SizedBox(height: 16),
            _Section(
              padding: const EdgeInsets.all(20),
              child: CloudPanel(
                controller: c,
                cloud: widget.cloud,
                onChanged: () => setState(() {}),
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
                (
                  'Breaks',
                  'A 15-minute break lifts limits and Lock hours, but rule apps still need earned minutes.',
                ),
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
    if (settings == true && mounted) setState(() => _page = 4);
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
  }) => MergeSemantics(
    child: InkWell(
      onTap: onChanged == null ? null : () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: _settingRow(
        title,
        description,
        notice: notice,
        action: action,
        control: Switch(value: value, onChanged: onChanged),
        small: true,
      ),
    ),
  );

  Widget _blocked(BuildContext context) {
    final source = c.blockedSource!;
    return BlockScreen(
      controller: c,
      source: source,
      onBack: c.dismissBlock,
      onNeedTime: c.canAskForPass(source)
          ? () => _askForPass(source, theme: Theme.of(context))
          : null,
    );
  }

  Widget _empty(String title, String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 46),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        Text(
          message,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 13,
            height: 1.6,
          ),
        ),
      ],
    ),
  );

  Widget _notice(String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: colors.tertiary,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: colors.onSurfaceVariant,
            height: 1.6,
          ),
        ),
      ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.child, this.padding = EdgeInsets.zero});
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}
