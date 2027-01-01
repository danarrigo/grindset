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
import 'ui/day_calendar.dart';
import 'ui/duration_dialog.dart';
import 'ui/desktop_shell.dart';
import 'ui/breathing_screen.dart';
import 'ui/error_text.dart';
import 'ui/focus_screen.dart';
import 'ui/lock_hours_page.dart';
import 'ui/onboarding.dart';
import 'ui/schedule_summary.dart';
import 'ui/source_label.dart';
import 'platform/windows_apps.dart';
import 'ui/rule_editor.dart';
import 'ui/rule_starters.dart';
import 'ui/updates_panel.dart';
import 'ui/tracking_health_panel.dart';
import 'ui/focus_profiles_panel.dart';
import 'ui/weekly_insights_panel.dart';
import 'ui/unlock_pause_dialog.dart';

part 'ui/home/activity_page.dart';
part 'ui/home/rules_page.dart';
part 'ui/home/devices_page.dart';
part 'ui/home/settings_page.dart';

class GrindsetApp extends StatefulWidget {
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
  State<GrindsetApp> createState() => _GrindsetAppState();
}

class _GrindsetAppState extends State<GrindsetApp> {
  final _home = GlobalKey<_HomeState>();
  late ThemeMode _themeMode;
  late bool _showingWindowsBlock;

  Listenable get _source => widget.changes ?? widget.controller;
  ThemeMode get _currentThemeMode =>
      widget.themeMode ?? widget.controller.themeMode;
  bool get _currentWindowsBlock =>
      widget.controller.tracker.isWindows &&
      widget.controller.blockedSource != null;

  @override
  void initState() {
    super.initState();
    _themeMode = _currentThemeMode;
    _showingWindowsBlock = _currentWindowsBlock;
    _source.addListener(_syncRoot);
  }

  @override
  void didUpdateWidget(covariant GrindsetApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSource = oldWidget.changes ?? oldWidget.controller;
    if (oldSource != _source) {
      oldSource.removeListener(_syncRoot);
      _source.addListener(_syncRoot);
    }
    _themeMode = _currentThemeMode;
    _showingWindowsBlock = _currentWindowsBlock;
  }

  void _syncRoot() {
    final nextTheme = _currentThemeMode;
    final nextBlock = _currentWindowsBlock;
    if (nextTheme == _themeMode && nextBlock == _showingWindowsBlock) return;
    setState(() {
      _themeMode = nextTheme;
      _showingWindowsBlock = nextBlock;
    });
  }

  @override
  void dispose() {
    _source.removeListener(_syncRoot);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Grindset',
    debugShowCheckedModeBanner: false,
    theme: grindsetTheme(Brightness.light),
    darkTheme: grindsetTheme(Brightness.dark),
    themeMode: _themeMode,
    // The Windows block covers every route, open dialogs included, while
    // the pages stay mounted underneath.
    builder: (context, navigator) => Stack(
      fit: StackFit.expand,
      children: [
        navigator!,
        if (_showingWindowsBlock)
          Theme(
            data: grindsetTheme(Brightness.dark),
            child: HeroControllerScope.none(
              child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (context, _, _) => ListenableBuilder(
                    listenable: _source,
                    builder: (context, _) {
                      final source = widget.controller.blockedSource;
                      return Scaffold(
                        body: source == null
                            ? const SizedBox.shrink()
                            : _home.currentState?._blocked(context, source) ??
                                  const SizedBox.shrink(),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    home: _Home(
      key: _home,
      controller: widget.controller,
      cloud: widget.cloud,
      startupWarning: widget.startupWarning,
      enableStartup: widget.enableStartup,
      exportData: widget.exportData,
      resetDevice: widget.resetDevice,
      changes: widget.changes,
      openLink: widget.openLink,
    ),
  );
}

class _Home extends StatefulWidget {
  const _Home({
    super.key,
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

enum _ActivityView { today, calendar, week }

class _HomeState extends State<_Home> {
  AppController get c => widget.controller;
  ColorScheme get colors => Theme.of(context).colorScheme;
  var _page = 0;
  var _minutes = 25;
  var _phase = SessionPhase.focus;
  bool _busy = false;

  /// The last session when the next one's length or kind was chosen here.
  String? _configuredAfter;

  /// The finished session whose follow-up was already offered.
  String? _offeredAfter;
  _ActivityView _activityView = _ActivityView.today;

  /// Activity's device filter: null for all devices, else a device id.
  String? _activityDevice;
  final _pageScroll = ScrollController();
  final _focusMenuKey = GlobalKey();
  int _timezoneMenuKey = 0;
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
    final session = c.session;
    if (session != null && session.running(c.now)) _phase = session.phase;
    _minutes = c.preferredMinutes(_phase);
  }

  @override
  void dispose() {
    _breathingTimer?.cancel();
    _pageScroll.dispose();
    super.dispose();
  }

  /// setState for the page extensions, which cannot call it themselves.
  void _update(VoidCallback change) => setState(change);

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
            .showSnackBar(SnackBar(content: Text(errorText(error))));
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
        because: c.unlockPauseBecause,
        action: action,
      ),
    );
    if (reason == null || !mounted) return false;
    await c.recordUnlock(what, reason, takeBreak: takeBreak);
    return true;
  }

  /// The open dialog of [_askForPass], and what it still asks for: null once
  /// the AI has said yes.
  DialogRoute<String>? _passDialog;
  String? _passAskedFor;

  /// Asks an AI for a few minutes in the blocked [source].
  /// With [from], the dialog opens on the navigator above the block screen.
  Future<void> _askForPass(String source, {BuildContext? from}) async {
    // On Android the block screen can ask again while a dialog waits here.
    if (_passDialog case final open? when open.isActive) {
      if (_passAskedFor == source) return;
      open.navigator?.removeRoute(open);
    }
    final name = displayName(c, source);
    var dialogOpen = true;
    final route = DialogRoute<String>(
      context: from ?? context,
      barrierDismissible: false,
      builder: (_) => Theme(
        data: Theme.of(from ?? context),
        child: UnlockPauseDialog(
          what: 'open $name',
          // The AI is the check here; no wait on top of it.
          seconds: 0,
          because: c.blockedBecause(source),
          judge: (reason) async {
            final verdict = await c.requestPass(
              source,
              name: name,
              reason: reason,
              dialogOpen: () => dialogOpen,
            );
            if (verdict.allow) _passAskedFor = null;
            return verdict;
          },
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
    void closeWhenUnblocked() {
      if (c.blockedSource == source || !route.isActive) return;
      if (route.isCurrent) {
        route.navigator?.pop();
      } else {
        route.navigator?.removeRoute(route);
      }
    }

    _passDialog = route;
    _passAskedFor = source;
    if (c.tracker.isWindows) c.addListener(closeWhenUnblocked);
    final String? reason;
    try {
      reason = await Navigator.of(
        from ?? context,
        rootNavigator: true,
      ).push(route);
    } finally {
      dialogOpen = false;
      if (c.tracker.isWindows) {
        c.removeListener(closeWhenUnblocked);
        c.releaseWindowsBlock();
      }
    }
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
    if ((c.strictLock ?? c.earnedLock) != null) {
      return _run(() async => c.requireEarnedUnlocked('reset this device'));
    }
    if (c.needsEarnedUnlockPause &&
        !await _passUnlockPause('reset this device')) {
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
  static final _phoneRowAction = TextButton.styleFrom(
    minimumSize: const Size(56, 40),
    alignment: Alignment.centerRight,
  );

  Future<void> _editFocusHours() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LockHoursPage(
        schedule: c.lockSchedule,
        saved: c.focusHoursSaved,
        location: c.location,
        now: () => c.now,
        focusRules: [
          for (final rule in c.rules)
            if (rule.focusBlock) rule.name,
        ],
        onSave: (next) async {
          var saved = false;
          await _run(() async {
            await c.setFocusHours(
              next.schedules,
              events: next.events,
              skips: next.skips,
            );
            saved = true;
          });
          return saved;
        },
      ),
    ),
  );

  /// With [opened], [rule] is that saved rule with a change to look at first.
  Future<void> _editRule({
    ActivityRule? rule,
    RulePreset? preset,
    ActivityRule? opened,
  }) async {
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
          recentUse: recentUse.all,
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
          sources: recentUse.here,
          known: seen,
        ),
      ),
    );
    if (result != null && mounted) {
      await _run(() async {
        await c.saveRule(
          result,
          baseRevision: baseRevision,
          opened: opened ?? rule,
        );
        if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
      });
    }
  }

  Future<void> _deleteRule(ActivityRule rule) async {
    // Strict mode explains why instead of asking first.
    if (c.strictLock != null ||
        (c.earnedLock != null && rule.gatesEarnedTime)) {
      return _run(() => c.deleteRule(rule.id));
    }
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
            _configuredAfter = c.session?.id;
          });
        }
      });
    }
  }

  Future<void> _endSession(BuildContext dialogContext) async {
    if (c.strictLock != null && c.focusing) {
      return _run(c.endSession);
    }
    // The pause asks for a reason instead of a plain confirmation.
    if (c.needsUnlockPause && c.focusing) {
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
      final showingWindowsBlock =
          c.tracker.isWindows && c.blockedSource != null;
      if (!c.onboarded) {
        final onboarding = Onboarding(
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
          onSignIn: widget.cloud == null ? null : _signInFromOnboarding,
          onHaveAccount: widget.cloud == null ? null : _signInFromOnboarding,
          signedIn: widget.cloud?.client.auth.currentUser != null,
          onDone: () => _run(c.finishOnboarding),
        );
        return Offstage(offstage: showingWindowsBlock, child: onboarding);
      }
      final desktop = _desktopLayout;
      final workspace = _page == 0 ? _focusHome() : _secondaryPages(desktop);
      if (!desktop) {
        return Offstage(offstage: showingWindowsBlock, child: workspace);
      }
      return Offstage(
        offstage: showingWindowsBlock,
        child: Theme(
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
                Positioned.fill(child: _blocked(context, c.blockedSource!)),
            ],
          ),
        ),
        bottomNavigationBar: desktop ? null : _tabBar(context),
      ),
    );
  }

  /// How far text grows in the bars at the top and bottom, as in Material's
  /// own navigation bar. Larger, it runs over what is beside it.
  static const _maxBarText = 1.3;

  Widget _tabBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: _maxBarText);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxBarText,
      child: CupertinoTabBar(
        currentIndex: _page,
        onTap: (index) => setState(() => _page = index),
        height: math.max(58.0, 46 + text.scale(12)),
        activeColor: colors.onSurface,
        inactiveColor: colors.onSurfaceVariant,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: colors.outlineVariant, width: .5),
        ),
        iconSize: 22,
        items: [
          for (var i = 0; i < _pages.length; i++)
            BottomNavigationBarItem(
              icon: Icon(_icons[i], key: ValueKey('nav-$i')),
              label: _pages[i],
            ),
        ],
      ),
    );
  }

  static final ThemeData _lightFocusTheme = grindsetTheme(
    Brightness.light,
  ).copyWith(scaffoldBackgroundColor: FocusPalette.light.background);
  static final ThemeData _darkFocusTheme = grindsetTheme(
    Brightness.dark,
  ).copyWith(scaffoldBackgroundColor: FocusPalette.dark.background);

  /// The app's theme with the Focus page's own background.
  ThemeData _focusTheme(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? _darkFocusTheme
      : _lightFocusTheme;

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
                      Positioned.fill(
                        child: _blocked(context, c.blockedSource!),
                      ),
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
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: _maxBarText,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Grindset',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.6,
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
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
                ],
              ),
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
    final paused = c.pausedFocus != null && !running;
    // A session resumed after a pause is saved in parts.
    Duration before(String rootId, String? except) => c.history
        .where((s) => s.rootId == rootId && s.id != except)
        .fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));
    final dayStart = accountDay(now, c.location).$1;
    final endedToday =
        active != null &&
        !now.isBefore(active.end) &&
        active.end.isAfter(dayStart);
    final completed = endedToday && _configuredAfter != active.id && !paused;
    // After a finished focus, offer a break; after a break, offer focus. One
    // tap, never started automatically. A session ended early was stopped,
    // not finished, so the same phase is offered again. Offered once, so the
    // menu can change it, and only that day: the next one starts with focus.
    final finished =
        completed &&
        ranFullLength(
          before(active.rootId, active.id) +
              active.end.difference(active.start),
        );
    if (_lockInMinutes != null) {
      // Lock in was pressed: what it offered then is what starts.
    } else if (completed && _offeredAfter != active.id) {
      _offeredAfter = active.id;
      _phase =
          finished &&
              active.phase == SessionPhase.focus &&
              c.breaksBetweenSessions
          ? SessionPhase.rest
          : SessionPhase.focus;
      _minutes = c.preferredMinutes(_phase);
    } else if (_offeredAfter != null && !running && !endedToday) {
      _offeredAfter = null;
      _phase = SessionPhase.focus;
      _minutes = c.preferredMinutes(_phase);
    }
    // Breaks turned off: the next session is focus.
    if (!c.breaksBetweenSessions &&
        _phase == SessionPhase.rest &&
        !running &&
        !paused) {
      _phase = SessionPhase.focus;
      _minutes = c.preferredMinutes(_phase);
    }
    final phase = running
        ? active!.phase
        : paused
        ? SessionPhase.focus
        : _phase;
    final setup = setupSteps(c);
    final setupDone = setup.where((s) => s.done).length;
    final nearLimits = c.nearLimits;
    void open(int page) => setState(() => _page = page);
    final notices = [
      if (c.onBreak && !c.strictMode)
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
      if (widget.cloud?.clockAhead case final ahead?)
        FocusNotice(
          '${clockAheadLabel(ahead)}. New sessions can\'t sync yet.',
          onTap: () => open(4),
        ),
    ];
    String clock(int minute) =>
        TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);
    final focusBlocks = c.rules.where((r) => r.focusBlock).length;
    final lockedRules = c.rules
        .where((r) => r.focusBlock && r.sources.any((s) => shutHere(c, [s])))
        .length;
    final hoursEnd = c.focusHoursEnd;
    final hoursStart = c.focusHoursNextStart;
    final hoursEndsAt = c.focusHoursEndsAt;
    // Blocks that touch can lock for longer than a day.
    final hoursEndDay =
        hoursEndsAt != null &&
            hoursEndsAt.difference(c.now) >= const Duration(days: 1)
        ? '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][tz.TZDateTime.from(hoursEndsAt, c.location).weekday - 1]} '
        : '';
    // Lock hours lock apps on a schedule; focus is still a timer you start.
    final focusHours = hoursEnd != null
        ? FocusHoursBanner(
            active: true,
            title: 'Lock hours until $hoursEndDay${clock(hoursEnd)}',
            detail: focusBlocks == 0
                ? 'No rules lock during Lock hours yet'
                : !c.trackingEnabled
                ? 'Tracking is off, so nothing is locked'
                : c.onBreak && !c.strictMode
                ? 'On a break'
                : lockedRules == 0
                ? 'Nothing is locked on this device now'
                : '$lockedRules ${lockedRules == 1 ? 'rule is' : 'rules are'} locked now',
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
    double share(Duration done, Duration left) {
      final total = (done + left).inMicroseconds;
      return total <= 0 ? 1.0 : (done.inMicroseconds / total).clamp(0.0, 1.0);
    }

    final shut = shutWhileFocusing(c);
    final shutNow = [
      if (hoursEnd != null ||
          paused ||
          (running && phase == SessionPhase.focus))
        for (final item in shut)
          if (shutHere(c, item.sources)) item,
    ];
    final sessionsToday = c.history
        .where(
          (s) =>
              s.phase == SessionPhase.focus &&
              s.start.isBefore(now) &&
              s.end.isAfter(dayStart),
        )
        .map((s) => s.rootId)
        .toSet()
        .length;
    final focused = c.focusedToday;
    return FocusScreen(
      showBrand: !_desktopLayout,
      menuButtonKey: _focusMenuKey,
      remaining: paused
          ? c.pausedFocus!.left
          : completed
          ? Duration(minutes: _minutes)
          : running
          ? active!.remaining(now)
          : Duration(minutes: _minutes),
      running: running || paused,
      paused: paused,
      onPause: _busy || !running || phase != SessionPhase.focus
          ? null
          : () => _run(c.pauseSession),
      onResume: _busy || !paused ? null : () => _run(c.resumeSession),
      actionLabel: running || paused
          ? phase == SessionPhase.rest
                ? 'End break'
                : 'End session'
          : phase == SessionPhase.focus
          ? 'Lock in'
          : 'Start break',
      minutes: running || paused ? null : _minutes,
      durations: phase == SessionPhase.focus
          ? const [15, 25, 50, 90]
          : const [5, 10, 15, 30],
      onDuration: running || paused ? null : _chooseDuration,
      progress: paused
          ? FocusProgress(
              part: share(before(c.pausedFocus!.id, null), c.pausedFocus!.left),
              label: 'Focus paused',
              detail: shutNow.isEmpty ? '' : 'apps stay shut',
            )
          : running
          ? FocusProgress(
              part: share(
                before(active!.rootId, active.id) +
                    now.difference(active.start),
                active.remaining(now),
              ),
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
              shut: shutNow,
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
      onMenu: _busy
          ? null
          : () => _focusMenu(context, running: running || paused),
      onAction: _busy
          ? null
          : running || paused
          ? () => _endSession(context)
          : phase == SessionPhase.focus
          ? _lockIn
          : _start,
    );
  }

  /// Lock in. The first time timer notifications need an Android
  /// permission, asks once whether to allow it, then starts as usual.
  Future<void> _lockIn() async {
    if (_lockInMinutes != null) return;
    setState(() => _lockInMinutes = _minutes);
    if (await c.shouldAskTimerPermission() && mounted) {
      final allow = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Get told when the timer ends?'),
          content: const Text(
            'Android asks to allow notifications, and alarms so the notice comes on time.',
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
      try {
        await c.answerTimerPermission(allow: allow == true);
      } catch (_) {}
    }
    if (mounted) _beginBreathing();
  }

  /// Not run through [_run]: a busy flag would hide the chips mid-save and
  /// make the screen jump.
  void _chooseDuration(int minutes) {
    if (_busy) return;
    setState(() {
      _minutes = minutes;
      _configuredAfter = c.session?.id;
    });
    c.setPreferredMinutes(_phase, minutes).catchError((Object error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorText(error))));
      }
    });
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

  /// How long the phone stays awake after the calm minute, to save and sync
  /// the new session.
  static const _awakeAfter = Duration(seconds: 30);
  DateTime? _breathingSince;
  Timer? _breathingTimer;

  /// The focus minutes on screen when Lock in was pressed, until that session
  /// starts or is cancelled.
  int? _lockInMinutes;

  void _beginBreathing() {
    setState(() => _breathingSince = c.now);
    // The timer stands still while a phone sleeps, the clock does not.
    _breathingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final due = _breathingSince!.add(_calmMinute);
      if (timer.tick >= _calmMinute.inSeconds || !c.now.isBefore(due)) {
        _endBreathing();
      }
    });
    c.tracker.keepAndroidAwake(_calmMinute + _awakeAfter);
  }

  void _cancelBreathing() {
    _breathingTimer?.cancel();
    c.tracker.letAndroidSleep();
    setState(() => _breathingSince = _lockInMinutes = null);
  }

  void _endBreathing() {
    _breathingTimer?.cancel();
    final since = _breathingSince;
    if (since == null || !mounted) return;
    setState(() => _breathingSince = null);
    // A session started meanwhile (e.g. on another device) is left alone.
    if (c.session?.running(c.now) ?? false) {
      _lockInMinutes = null;
    } else {
      _start(since.add(_calmMinute));
    }
  }

  /// With [due], a session that starts later than that counts from then.
  void _start([DateTime? due]) => _run(() async {
    final lockIn = _lockInMinutes;
    try {
      await c.startSession(
        Duration(minutes: lockIn ?? _minutes),
        lockIn == null ? _phase : SessionPhase.focus,
        due: due,
      );
    } finally {
      _lockInMinutes = null;
    }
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
    final canBreak = c.breaksOffered && c.blockingNow != null && !c.onBreak;
    final breakLabel =
        'Take a ${AppController.breakLength.inMinutes}-minute break';
    final canSwitch = c.breaksBetweenSessions || _phase == SessionPhase.rest;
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
              if (canSwitch)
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
                    if (canSwitch)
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
        _configuredAfter = c.session?.id;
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

  /// The block screen, shown above every route from [context].
  Widget _blocked(BuildContext context, String source) => BlockScreen(
    controller: c,
    source: source,
    onBack: c.dismissBlock,
    onNeedTime: c.canAskForPass(source)
        ? () => _askForPass(source, from: context)
        : null,
  );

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
