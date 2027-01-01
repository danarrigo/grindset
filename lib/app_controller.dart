import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import 'core/activity.dart';
import 'core/earned_balance.dart';
import 'core/focus_session.dart';
import 'core/focus_profile.dart';
import 'core/block_warning.dart';
import 'core/budget_warning.dart';
import 'core/service_catalog.dart';
import 'core/site_limit.dart';
import 'data/local_store.dart';
import 'data/shared_state.dart';
import 'platform/native_tracker.dart';
import 'platform/browser_bridge.dart';
import 'platform/update_watch.dart';
import 'platform/completion_alerts.dart';
import 'platform/site_logos.dart';

/// A change strict mode does not allow right now. Its message is for people.
class StrictModeLocked implements Exception {
  StrictModeLocked(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A loosening change that waits for the unlock pause: a reason and a
/// countdown, shown by the app before it tries again.
class UnlockPauseNeeded implements Exception {
  UnlockPauseNeeded(this.what);

  /// What is being unlocked, as in "you can't [what] right now".
  final String what;
  @override
  String toString() => 'Give a reason to $what.';
}

/// One time the unlock pause was passed on this device.
typedef UnlockRecord = ({DateTime at, String what, String reason});

/// A stretch of use today on this device in one app or site, pieces less
/// than a minute apart joined. [studied] when study time covers all its use;
/// [studyIds] are this device's ended study periods over it, which undo
/// removes.
typedef StudySession = ({
  String source,
  DateTime start,
  DateTime end,
  Duration used,
  bool studied,
  List<String> studyIds,
});

/// An AI's answer to a reason to unlock. [minutes] is how long it allows
/// one app or site for, when asked about one.
typedef UnlockVerdict = ({bool allow, String message, int? minutes});

/// Asks an AI whether [reason] is good enough to [what] while blocking is
/// on [because]. With [forPass], a yes lets one pass for [source] sync. May
/// throw an exception whose message is for people.
typedef UnlockJudge = Future<UnlockVerdict> Function({
  required String what,
  required String because,
  required String reason,
  required String localTime,
  required int unlocksToday,
  required String source,
  required bool forPass,
});

class AppController extends ChangeNotifier {
  AppController({
    required this.store,
    required this.tracker,
    this.completionAlerts,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final LocalStore store;
  late final sharedState = SharedState(store, clock: () => now);
  final Map<String, int> _ruleRevisions = {};
  int ruleRevision(String id) => _ruleRevisions[id] ?? 0;
  final NativeTracker tracker;
  final CompletionAlerts? completionAlerts;
  bool completionAlertsEnabled = true;
  bool budgetWarningsEnabled = false;

  /// A notice before the app or site in front gets blocked. This device only.
  bool blockWarningsEnabled = true;

  /// After a focus session, offer a break. This device only.
  bool breaksBetweenSessions = true;

  /// When every "while I'm focusing" rule blocks without a timer. Shared by
  /// all of the account's devices; empty when Lock hours are off.
  LockSchedule lockSchedule = LockSchedule();

  /// The weekly blocks of [lockSchedule].
  List<ScheduleWindow> get focusHours => lockSchedule.schedules;

  /// The times Focus hours use when on; kept while they are off.
  List<ScheduleWindow> focusHoursSaved = const [];

  bool get inFocusHours => lockSchedule.contains(now, location);

  /// Whether Lock hours have a weekly block or a one-off block still to come.
  bool get lockHoursOn => lockSchedule.isOn(now, location);

  /// Whether Grindset starts with Windows; null where it is not managed.
  bool? get windowsStartup => _windowsStartup;
  bool? _windowsStartup;
  set windowsStartup(bool? value) {
    if (value == _windowsStartup) return;
    _windowsStartup = value;
    notifyListeners();
  }

  /// Whether the first-launch walkthrough is done (or skipped) on this device.
  bool onboarded = true;

  Future<void> finishOnboarding() async {
    await store.saveSetting('onboarded', 'true');
    onboarded = true;
    notifyListeners();
  }

  /// Creates a rule from a starter during onboarding.
  Future<void> addStarterRule(String name, Set<String> sources, int? minutes) =>
      saveRule(
        ActivityRule(
          id: _uuid.v4(),
          name: name,
          sources: sources.toList(),
          dailyMinutes: minutes,
        ),
      );

  /// Strict mode: while blocking is in force, nothing can be loosened.
  /// Shared by all of the account's devices.
  bool strictMode = false;

  /// When strict mode is locked, why: "during Focus hours". Null otherwise.
  String? get strictLock => strictMode ? blockingNow : null;

  /// Whether a blocking rule's apps are shut because no earned time is left.
  bool get outOfEarnedTime =>
      earnedTimeEnabled && _gatingRules.isNotEmpty && earnedLeft <= 0;

  /// With strict mode on and no earned time left, why earned time and the
  /// rules that need it can only get stricter. Null otherwise.
  String? get earnedLock =>
      strictMode && outOfEarnedTime ? 'while no earned time is left' : null;

  /// Like [requireUnlocked], and also refuses while [earnedLock] holds or,
  /// without strict mode, asks for the unlock pause with no earned time left.
  void requireEarnedUnlocked(String what) {
    requireUnlocked(what);
    final lock = earnedLock;
    if (lock != null) {
      throw StrictModeLocked('Strict mode: you can\'t $what $lock.');
    }
    if (needsEarnedUnlockPause) throw UnlockPauseNeeded(what);
  }

  /// Why blocking is in force right now, as in "locked during Focus hours",
  /// or null when nothing blocks. A break does not count.
  String? get blockingNow {
    if (focusing) return 'during your focus session';
    if (inFocusHours) return 'during Lock hours';
    for (final rule in rules) {
      final reason = blockingReason(
        rule: rule,
        now: now,
        location: location,
        intervals: usage,
        study: _studyTime,
      );
      if (reason == null) continue;
      return reason == 'Daily budget reached'
          ? 'while a daily limit is reached'
          : 'during a scheduled block';
    }
    return null;
  }

  /// The site in the front browser's address bar, read only when its
  /// extension is not reporting (Windows). A new tab has no host.
  ({String source, String? host})? _addressBar;
  ({String host, DateTime at})? _closedSite;

  String? _addressBarSite(String source) {
    final bar = _addressBar;
    return bar?.source == source && bar?.host != null
        ? 'web:${bar!.host}'
        : null;
  }

  /// How long after the last change to its text an address bar still counts as
  /// being typed in. As kTypingGraceMs in windows/runner/address_text.h.
  static const typingGrace = Duration(seconds: 5);

  /// Closes a blocked site's tab in the front browser. Returns whether it did.
  Future<bool> _closeBlockedSite(ForegroundApp browser, String host) async {
    final reason = restrictionForSource('web:$host');
    if (reason == null) return false;
    // The tab takes a moment to close; do not close a second one meanwhile.
    final last = _closedSite;
    if (last != null &&
        last.host == host &&
        now.difference(last.at) < const Duration(seconds: 3)) {
      return true;
    }
    if (!await tracker.closeBrowserTab(browser.processId)) return false;
    _closedSite = (host: host, at: now);
    unawaited(
      completionAlerts?.showSiteClosed(host, reason).catchError((_) {}),
    );
    return true;
  }

  /// What Android's tracking notification was last given to show.
  String? _androidEarnedTitle;

  String? _foregroundSource;
  DateTime _foregroundSince = DateTime.utc(0);

  /// The browsers Windows lists as installed, also those the catalog lacks.
  Set<String> _installedBrowsers = const {};
  DateTime? _installedBrowsersAt;
  static const _browserRefreshInterval = Duration(minutes: 10);
  Object? _lastUiSignature;

  bool _isBrowser(String source) =>
      serviceFor(source)?.category == 'Whole browser' ||
      _installedBrowsers.contains(source);

  /// A browser in front whose Grindset extension has not reported since it
  /// came to the front, while websites are blocked. Switching to a browser
  /// makes a running extension report within a moment, so this allows a few
  /// seconds' grace.
  bool _browserWithoutExtension(String source) {
    final bridge = browserBridge;
    if (bridge == null ||
        _addressBar?.source == source ||
        !source.startsWith('windows:') ||
        !_isBrowser(source) ||
        (websiteRestrictions()['blocked'] as List).isEmpty) {
      return false;
    }
    final since = _foregroundSource == source ? _foregroundSince : now;
    if (now.difference(since) < const Duration(seconds: 10)) return false;
    final heard = bridge.lastHeartbeat(source);
    return heard == null ||
        heard.isBefore(since) ||
        now.difference(heard) > const Duration(seconds: 40);
  }

  /// Throws [StrictModeLocked] when strict mode does not allow [what] now.
  void requireUnlocked(String what) {
    final lock = strictLock;
    if (lock != null) {
      throw StrictModeLocked('Strict mode: you can\'t $what $lock.');
    }
    if (needsUnlockPause) throw UnlockPauseNeeded(what);
  }

  /// Seconds to wait, with a reason, before loosening anything while
  /// blocking is in force. 0 turns the pause off. This device only.
  int unlockPause = 0;
  static const unlockPauses = [0, 30, 60, 300];

  /// After the pause is passed, the change it was for may go ahead.
  DateTime? _unlockedForChange;

  /// The AI that judges reasons, when this device can reach one.
  UnlockJudge? askAi;

  /// Time an AI allowed in one blocked app or site, by source, until when.
  /// It lifts that source's rules, even in strict mode.
  Map<String, DateTime> passes = const {};
  static const maxPass = Duration(minutes: 60);
  Timer? _passTimer;

  /// A blocked app whose block screen asked for time, for the app to ask
  /// about. Cleared by [takePassRequest].
  String? passRequest;

  void requestPassFor(String source) {
    passRequest = source;
    _changed();
  }

  String? takePassRequest() {
    final source = passRequest;
    passRequest = null;
    return source;
  }

  /// When [source]'s pass ends, or null without one.
  DateTime? passUntil(String source) {
    final target = passTarget(source);
    DateTime? latest;
    for (final pass in passes.entries) {
      if (now.isBefore(pass.value) &&
          (latest == null || pass.value.isAfter(latest)) &&
          passSources(pass.key).any(
            (s) => matchesSource(s, source) || matchesSource(s, target),
          )) {
        latest = pass.value;
      }
    }
    return latest;
  }

  /// Whether an AI can give [source] time now: it is blocked by a rule, not
  /// by strict mode's own lock.
  bool canAskForPass(String source) {
    if (askAi == null) return false;
    final reason = restrictionForSource(source);
    return reason != null && !reason.startsWith('Strict mode');
  }

  /// What blocks [source] now and from when until when, for its block
  /// screen. [from] is null for a daily limit, which ends at midnight. Null
  /// when nothing does, or when it is strict mode's own lock.
  ({String label, DateTime? from, DateTime until})? blockSpan(String source) =>
      _spanFor(source, restrictionForSource(source), {});

  /// [blockSpan] for an already decided [reason]. [spans] remembers each
  /// rule's current window, and Lock hours' under null, across calls made at
  /// the same moment.
  ({String label, DateTime? from, DateTime until})? _spanFor(
    String source,
    String? reason,
    Map<ActivityRule?, (DateTime, DateTime)?> spans,
  ) {
    (DateTime, DateTime)? latest(Iterable<(DateTime, DateTime)?> found) {
      (DateTime, DateTime)? last;
      for (final span in found) {
        if (span != null && (last == null || span.$2.isAfter(last.$2))) {
          last = span;
        }
      }
      return last;
    }

    (DateTime, DateTime)? windowNow(
      ActivityRule? rule,
      Iterable<ScheduleWindow> windows,
    ) => spans.putIfAbsent(
      rule,
      () => latest(windows.map((w) => w.span(now, location))),
    );

    switch (reason) {
      case 'Focus session in progress':
        final current = session;
        // Paused, it has no end yet.
        if (current == null || !current.focusing(now)) return null;
        return (
          label: 'Focus session',
          from: current.start,
          until: current.end,
        );
      case 'Lock hours':
        final span = spans.putIfAbsent(
          null,
          () => lockSchedule.span(now, location),
        );
        if (span == null) return null;
        return (label: 'Lock hours', from: span.$1, until: span.$2);
      case 'Scheduled restriction':
        final span = latest([
          for (final rule in rules)
            if (rule.sources.any((s) => matchesSource(s, source)))
              windowNow(rule, rule.schedules),
        ]);
        if (span == null) return null;
        return (label: 'Scheduled block', from: span.$1, until: span.$2);
      case 'Daily budget reached':
        return (
          label: 'Daily limit reached',
          from: null,
          until: accountDay(now, location).$2,
        );
      default:
        return null;
    }
  }

  /// Why [source] is blocked, as in "during Focus hours".
  String blockedBecause(String source) =>
      switch (restrictionForSource(source)) {
        'Lock hours' => 'during Lock hours',
        'Focus session in progress' => 'during your focus session',
        'Daily budget reached' => 'because its daily limit is reached',
        'Scheduled restriction' => 'during a scheduled block',
        noEarnedTime => 'because no earned time is left',
        _ => 'right now',
      };

  /// Asks the AI for time in [source], called [name] for people. When it
  /// agrees, [source] opens for the minutes it gave, unless the dialog that
  /// asked was closed meanwhile.
  Future<UnlockVerdict> requestPass(
    String source, {
    required String name,
    required String reason,
    bool Function()? dialogOpen,
  }) async {
    final judge = askAi;
    final trimmed = reason.trim();
    if (trimmed.isEmpty) throw ArgumentError('Give a reason.');
    if (judge == null || !canAskForPass(source)) {
      return (
        allow: false,
        message: judge == null
            ? 'The AI check isn\'t available here.'
            : '$name isn\'t blocked by a rule right now.',
        minutes: null,
      );
    }
    final local = tz.TZDateTime.from(now, location);
    final verdict = await judge(
      what: 'open $name',
      because: blockedBecause(source),
      reason: trimmed,
      localTime:
          '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][local.weekday - 1]} '
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}',
      unlocksToday: unlocksToday.length,
      source: passTarget(source),
      forPass: true,
    );
    if (!verdict.allow) return verdict;
    if (dialogOpen?.call() == false) {
      return (allow: false, message: '', minutes: null);
    }
    final minutes = (verdict.minutes ?? 5).clamp(1, maxPass.inMinutes);
    await _logUnlock(now, 'open $name for $minutes min', trimmed);
    await _grantPass(
      passTarget(source),
      name,
      minutes,
      dialogOpen: dialogOpen,
    );
    return (allow: true, message: verdict.message, minutes: minutes);
  }

  /// Opens [source] for [minutes]: a pass that lifts its rules until then.
  Future<void> _grantPass(
    String source,
    String name,
    int minutes, {
    bool Function()? dialogOpen,
  }) async {
    final at = now;
    // Recorded for the account first: every device leaves this time uncounted.
    await store.putAiPasses([
      AiPass(
        id: _uuid.v4(),
        deviceId: deviceId,
        source: source,
        start: at,
        end: at.add(Duration(minutes: minutes)),
      ),
    ]);
    aiPasses = await store.aiPasses();
    onSharedChange?.call();
    passes = Map.unmodifiable({
      for (final pass in passes.entries)
        if (at.isBefore(pass.value) && pass.key != source) pass.key: pass.value,
      source: at.add(Duration(minutes: minutes)),
    });
    await _savePasses();
    unawaited(
      completionAlerts
          ?.showPass(name, minutes, passes[source]!)
          .catchError((_) {}),
    );
    final hold =
        dialogOpen?.call() == true &&
        tracker.isWindows &&
        blockedSource == source;
    if (hold) {
      _holdingWindowsBlock = true;
    } else if (blockedSource != null &&
        restrictionForSource(blockedSource!) == null) {
      dismissBlock();
    }
    _changed();
    if (!hold) requestForegroundCheck();
  }

  void releaseWindowsBlock() {
    if (!_holdingWindowsBlock) return;
    _holdingWindowsBlock = false;
    if (blockedSource != null && restrictionForSource(blockedSource!) == null) {
      dismissBlock();
    }
    requestForegroundCheck();
  }

  /// Whether apps in blocking rules open only on minutes earned by
  /// focusing. Shared by all of the account's devices.
  bool earnedTimeEnabled = true;

  /// Focused minutes that earn one minute in a blocked app. Shared too.
  int focusPerEarnedMinute = defaultFocusPerEarnedMinute;
  static const defaultFocusPerEarnedMinute = 5;
  static const maxFocusPerEarnedMinute = 120;

  /// Since when earned time is on, as the server recorded it. Turned off and
  /// on again the same account day, it keeps its start. App use before then
  /// does not count against today's earned minutes. Null counts the whole day.
  DateTime? earnedTimeEnabledAt;

  /// Minutes earned by focusing today: one per [focusPerEarnedMinute]
  /// focused, counting only time already focused.
  int get earnedToday => _earningFocus.inMinutes ~/ focusPerEarnedMinute;

  /// Today's focus that earns minutes.
  Duration get _earningFocus => focusedToday;

  /// The earned minutes to show, or null while no rule blocks anything and
  /// so nothing needs them.
  EarnedBalance? get earnedBalance {
    if (!earnedTimeEnabled || _gatingRules.isEmpty) return null;
    final balance = _earnedStatus();
    final focusedMinutes = _earningFocus.inMinutes;
    final nextIn = balance.left > 0
        ? focusPerEarnedMinute - focusedMinutes % focusPerEarnedMinute
        : (balance.usedMinutes + 1) * focusPerEarnedMinute - focusedMinutes;
    return EarnedBalance(
      left: balance.left,
      earned: earnedToday,
      nextIn: nextIn < 1 ? 1 : nextIn,
    );
  }

  /// Rules that block something. A rule that only tracks stays open without
  /// earned time.
  Iterable<ActivityRule> get _gatingRules =>
      rules.where((r) => r.gatesEarnedTime);

  ({
    DateTime at,
    Object rules,
    Object usage,
    Object history,
    Object aiPasses,
    Object study,
    DateTime? enabledAt,
    int usageCount,
    int earned,
    Duration used,
    int left,
  })?
  _earnedLeftCache;

  /// Recent AI passes across the account, whose time earned minutes skip.
  List<AiPass> aiPasses = const [];

  /// Earned minutes still to use today: what focus earned, less the time
  /// spent in the apps and sites of blocking rules on any device, overlapping
  /// time counted once. Time under an AI pass is not counted: the AI allowed
  /// it, so nothing is owed for it. Nor is time marked as study.
  int get earnedLeft => _earnedStatus().left;

  ({int left, int usedMinutes, int earned, Duration used}) _earnedStatus() {
    final cached = _earnedLeftCache;
    final at = now;
    final study = _studyTime;
    if (cached != null &&
        _sameSecond(cached.at, at) &&
        identical(cached.rules, rules) &&
        identical(cached.usage, usage) &&
        identical(cached.history, history) &&
        identical(cached.aiPasses, aiPasses) &&
        identical(cached.study, study) &&
        cached.enabledAt == earnedTimeEnabledAt &&
        cached.usageCount == usage.length) {
      return (
        left: cached.left,
        usedMinutes: cached.used.inMinutes,
        earned: cached.earned,
        used: cached.used,
      );
    }
    final gating = _gatingRules.toList();
    var used = Duration.zero;
    if (gating.isNotEmpty) {
      final (dayStart, end) = accountDay(at, location);
      final enabledAt = earnedTimeEnabledAt;
      final start = enabledAt != null && enabledAt.isAfter(dayStart)
          ? enabledAt
          : dayStart;
      used = combinedUsage(
        outsidePasses(countedUsage(gating, usage), [
          for (final pass in aiPasses)
            for (final source in passSources(pass.source))
              AiPass(
                id: pass.id,
                deviceId: pass.deviceId,
                source: source,
                start: pass.start,
                end: pass.end,
              ),
          ...study,
        ]),
        from: start,
        until: at.isBefore(end) ? at : end,
      );
    }
    final usedMinutes = used.inMinutes;
    final earned = earnedToday;
    final left = (earned - usedMinutes).clamp(0, 24 * 60);
    _earnedLeftCache = (
      at: at,
      rules: rules,
      usage: usage,
      history: history,
      aiPasses: aiPasses,
      study: study,
      enabledAt: earnedTimeEnabledAt,
      usageCount: usage.length,
      earned: earned,
      used: used,
      left: left,
    );
    return (left: left, usedMinutes: usedMinutes, earned: earned, used: used);
  }

  /// Recent ended study periods across the account. Their time counts
  /// against neither earned minutes nor daily limits.
  List<StudyPeriod> studyPeriods = const [];

  /// The study period running on this device: its app or site, since
  /// [start], last seen in front at [seen]. Kept on this device until it ends.
  ({String id, String source, DateTime start, DateTime seen})? studying;
  DateTime _studySavedSeen = DateTime.utc(0);

  /// The real app or site in front, best match first, for the study switch:
  /// on Windows the last one, as opening the tray puts the shell in front.
  List<String> _studyFront = const [];

  /// Grindset itself and the Windows shell: they never count as the app in
  /// front for the study switch. Android leaves its own surfaces out natively.
  static const _studyIgnored = {
    'windows:grindset.exe',
    'windows:explorer.exe',
    'windows:shellexperiencehost.exe',
    'windows:startmenuexperiencehost.exe',
    'windows:searchhost.exe',
    'windows:searchapp.exe',
    'windows:searchui.exe',
    'windows:shellhost.exe',
    'windows:textinputhost.exe',
  };

  ({DateTime at, Object periods, Object? active, List<StudyPeriod> value})?
  _studyTimeCache;

  /// Ended study periods and the running one, which counts until now.
  List<StudyPeriod> get _studyTime {
    final at = now;
    final active = studying;
    final cached = _studyTimeCache;
    if (cached != null &&
        _sameSecond(cached.at, at) &&
        identical(cached.periods, studyPeriods) &&
        cached.active == active) {
      return cached.value;
    }
    final value = List<StudyPeriod>.unmodifiable([
      for (final p in studyPeriods)
        if (p.id != active?.id) p,
      if (active != null && at.isAfter(active.start))
        StudyPeriod(
          id: active.id,
          deviceId: deviceId,
          source: active.source,
          start: active.start,
          end: at,
        ),
    ]);
    _studyTimeCache = (
      at: at,
      periods: studyPeriods,
      active: active,
      value: value,
    );
    return value;
  }

  String _studyName(String source) =>
      appDetails[source.startsWith('windows:') ? source.toLowerCase() : source]
          ?.label ??
      sourceName(source);

  String? get _studyRuleSource {
    final gating = _gatingRules.toList();
    return _studyFront
        .where(
          (s) => gating.any((r) => r.sources.any((c) => matchesSource(c, s))),
        )
        .firstOrNull;
  }

  /// What the study switch offers now: to start a study period for the app
  /// in front, or to end the running one. While the running one is paused
  /// for another blocking rule's app, it offers to study there instead. Null
  /// when it offers nothing: no blocking rule's app is in front, or it is
  /// blocked.
  ({bool start, String source, String label})? get studySwitch {
    final active = studying;
    if (active != null &&
        _studyFront.any((s) => matchesSource(active.source, s))) {
      return (start: false, source: active.source, label: 'Done studying');
    }
    final source = trackingEnabled ? _studyRuleSource : null;
    if (source == null ||
        (active != null && matchesSource(active.source, source)) ||
        restrictionForSource(source) != null) {
      return active == null
          ? null
          : (start: false, source: active.source, label: 'Done studying');
    }
    return (
      start: true,
      source: source,
      label: 'Studying: ${_studyName(source)}',
    );
  }

  /// Starts a study period for [source] if the switch offers it now, after
  /// ending a paused one when its app was last seen. It opens nothing: a
  /// blocked app is never offered.
  Future<void> startStudy(String source) async {
    final offer = studySwitch;
    if (offer == null || !offer.start || offer.source != source) return;
    if (studying != null) await endStudy();
    final at = now;
    studying = (id: _uuid.v4(), source: source, start: at, seen: at);
    await _saveStudy();
    _studyChanged();
  }

  static const studyShortcut = 'Ctrl+Alt+Shift+S';

  /// Whether Windows gave Grindset [studyShortcut], system-wide. It is
  /// asked for only while tracking is on.
  bool studyHotkeyRegistered = false;
  bool _studyTipShown = false;

  Future<void> _setStudyHotkey(bool enabled) async {
    if (!tracker.isWindows) return;
    var registered = false;
    try {
      registered = await tracker
          .setWindowsStudyHotkey(enabled)
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (registered == studyHotkeyRegistered) return;
    studyHotkeyRegistered = registered;
    _changed();
  }

  /// [studyShortcut] was pressed: ends the running study period, or starts
  /// one for the app in front, and says which in a notification.
  Future<void> studyHotkeyPressed() async {
    if (!trackingEnabled || _disposed) return;
    final alerts = completionAlerts;
    final active = studying;
    final offer = studySwitch;
    if (active != null && offer != null && !offer.start) {
      await endStudy();
      await alerts?.showStudy(
        'Done studying',
        '${_studyName(active.source)} counts again.',
      );
      return;
    }
    if (offer != null && offer.start) {
      await startStudy(offer.source);
      if (studying?.source == offer.source) {
        await alerts?.showStudy(
          'Studying: ${_studyName(offer.source)}',
          "This time doesn't count. Press $studyShortcut again when you're done.",
        );
      }
      return;
    }
    final blocked = _studyRuleSource;
    await alerts?.showStudy(
      'Study switch',
      blocked != null && restrictionForSource(blocked) != null
          ? "${_studyName(blocked)} is blocked now. The study switch can't open it."
          : 'Open an app or site from your blocking rules to study in it.',
    );
  }

  /// The first time the switch offers a start on this device, says once how
  /// to turn it on: [studyShortcut] on Windows, the tracking notification's
  /// button on Android.
  void _offerStudyTip() {
    if (_studyTipShown) return;
    if (tracker.isAndroid) return _offerAndroidStudyTip();
    if (!tracker.isWindows || !studyHotkeyRegistered) return;
    final alerts = completionAlerts;
    final offer = studySwitch;
    if (alerts == null || offer == null || !offer.start) return;
    _studyTipShown = true;
    unawaited(
      store.saveSetting('study_tip_shown', 'true').catchError((Object _) {}),
    );
    unawaited(
      alerts
          .showStudy(
            'Studying in ${_studyName(offer.source)}?',
            "Press $studyShortcut so it doesn't count.",
          )
          .catchError((Object _) => false),
    );
  }

  /// Android keeps it unshown when notifications are off, to try again when
  /// Grindset next starts.
  void _offerAndroidStudyTip() {
    final alerts = completionAlerts;
    final offer = studySwitch;
    if (alerts == null || offer == null || !offer.start) return;
    _studyTipShown = true;
    unawaited(() async {
      try {
        final shown = await alerts.showStudy(
          'Studying in ${_studyName(offer.source)}?',
          "Tap Studying on the Grindset notification so it doesn't count.",
        );
        if (shown && !_disposed) {
          await store.saveSetting('study_tip_shown', 'true');
        }
      } catch (_) {}
    }());
  }

  /// Ends the running study period, at the last time its app was in front.
  Future<void> endStudy() async {
    final active = studying;
    if (active == null) return;
    await _closeStudy(active.seen);
  }

  Future<void> _closeStudy(DateTime end) async {
    final active = studying;
    if (active == null) return;
    studying = null;
    final dayEnd = accountDay(active.start, location).$2;
    final until = end.isAfter(dayEnd) ? dayEnd : end;
    await store.transaction(() async {
      if (until.isAfter(active.start)) {
        await store.putStudyPeriods([
          StudyPeriod(
            id: active.id,
            deviceId: deviceId,
            source: active.source,
            start: active.start,
            end: until,
          ),
        ], now: until);
      }
      await store.saveSetting('active_study', '');
    });
    studyPeriods = await store.studyPeriods();
    onSharedChange?.call();
    _studyChanged();
  }

  Future<void> _saveStudy() async {
    final active = studying;
    if (active == null) return;
    final dayEnd = accountDay(active.start, location).$2;
    final until = active.seen.isAfter(dayEnd) ? dayEnd : active.seen;
    await store.transaction(() async {
      await store.saveSetting(
        'active_study',
        jsonEncode({
          'id': active.id,
          'source': active.source,
          'started_at': active.start.toIso8601String(),
          'seen_at': active.seen.toIso8601String(),
        }),
      );
      if (until.isAfter(active.start)) {
        await store.putStudyPeriods([
          StudyPeriod(
            id: active.id,
            deviceId: deviceId,
            source: active.source,
            start: active.start,
            end: until,
          ),
        ], now: until);
      }
    });
    _studySavedSeen = active.seen;
    if (until.isAfter(active.start)) {
      studyPeriods = await store.studyPeriods();
      onSharedChange?.call();
    }
  }

  /// A period still running when Grindset last stopped goes on if its app
  /// was in front within [studyAwayLimit] the same day, and otherwise ends
  /// when its app was last seen in front.
  Future<void> _loadStudy() async {
    studyPeriods = await store.studyPeriods();
    final saved = await store.setting('active_study');
    if (saved == null || saved.isEmpty) return;
    try {
      final value = jsonDecode(saved) as Map;
      studying = (
        id: value['id'] as String,
        source: value['source'] as String,
        start: DateTime.parse(value['started_at'] as String).toUtc(),
        seen: DateTime.parse(value['seen_at'] as String).toUtc(),
      );
    } on Object {
      studying = null;
      await store.saveSetting('active_study', '');
      return;
    }
    _studySavedSeen = studying!.seen;
    await _endFinishedStudy(notify: false);
  }

  /// How long a study period's app or site may be out of front, whatever
  /// is there instead, before the period ends when it was last seen. Until
  /// then it is paused: other apps count, and coming back goes on with it.
  static const studyAwayLimit = Duration(minutes: 5);

  Future<void> _endFinishedStudy({bool notify = true}) async {
    final active = studying;
    if (active == null) return;
    final at = now;
    if (at.isBefore(accountDay(active.start, location).$2) &&
        at.difference(active.seen) <= studyAwayLimit) {
      return;
    }
    await _closeStudy(active.seen);
    if (notify) _noteStudyEnded(active.source);
  }

  void _noteStudyEnded(String source) {
    final alerts = completionAlerts;
    if (alerts == null || _disposed) return;
    final name = _studyName(source);
    final String action;
    if (tracker.isAndroid) {
      action = "Tap Studying if you're still studying.";
    } else if (studyHotkeyRegistered) {
      action = "Press $studyShortcut if you're still studying.";
    } else {
      action = "Use Studying in the tray menu if you're still studying.";
    }
    unawaited(
      alerts
          .showStudy('Study ended', '$name counts again. $action')
          .catchError((Object _) => false),
    );
  }

  /// [front] is the real app in front and, for a browser, its site first;
  /// null for Grindset, the system's own surfaces or a lock screen. Another
  /// app in front pauses the running period, which [_endFinishedStudy] ends
  /// once it is away too long.
  Future<void> _observeStudy(List<String>? front) async {
    if (front != null && front.any(_studyIgnored.contains)) front = null;
    if (tracker.isWindows) {
      if (front != null) _studyFront = List.unmodifiable(front);
    } else {
      _studyFront = front == null ? const [] : List.unmodifiable(front);
    }
    if (_studyFront.isNotEmpty) requestAppDetails(_studyFront);
    _offerStudyTip();
    final active = studying;
    if (active == null || front == null) return;
    final at = now;
    if (front.any((s) => matchesSource(active.source, s))) {
      studying = (
        id: active.id,
        source: active.source,
        start: active.start,
        seen: at,
      );
      if (at.difference(_studySavedSeen) >= const Duration(seconds: 10)) {
        await _saveStudy();
      }
    }
  }

  ({bool start, String source, String label})? _androidStudy;
  bool _androidStudySent = false;

  /// Tells the tracking notification what its study button shows.
  Future<void> _showAndroidStudy() async {
    if (!tracker.isAndroid) return;
    final study = studySwitch;
    if (_androidStudySent && study == _androidStudy) return;
    await tracker.setAndroidStudy(
      label: study?.label,
      source: study?.source,
      start: study?.start ?? false,
    );
    _androidStudy = study;
    _androidStudySent = true;
  }

  void _studyChanged() {
    _changed();
    if (tracker.isAndroid) {
      unawaited(_showAndroidStudy().catchError((Object _) {}));
    }
  }

  (DateTime, DateTime) _utcDay(DateTime at) {
    final (start, end) = accountDay(at, location);
    DateTime utc(DateTime t) => DateTime.fromMicrosecondsSinceEpoch(
      t.microsecondsSinceEpoch,
      isUtc: true,
    );
    return (utc(start), utc(end));
  }

  bool _countedByStudySwitch(String source) => _gatingRules.any(
    (r) => r.sources.any((c) => matchesSource(c, source)),
  );

  /// Today's sessions on this device in those of [sources] the study switch
  /// counts, oldest first.
  List<StudySession> studySessions(Iterable<String> sources) {
    final at = now;
    final (dayStart, dayEnd) = _utcDay(at);
    final until = at.isBefore(dayEnd) ? at : dayEnd;
    final study = _studyTime;
    final sessions = <StudySession>[];
    for (final source in sources.toSet()) {
      if (!_countedByStudySwitch(source)) continue;
      final pieces = [
        for (final i in usage)
          if (i.deviceId == deviceId &&
              i.source == source &&
              i.end.isAfter(dayStart) &&
              i.start.isBefore(until))
            UsageInterval(
              id: i.id,
              deviceId: i.deviceId,
              source: source,
              start: i.start.isBefore(dayStart) ? dayStart : i.start,
              end: i.end.isAfter(until) ? until : i.end,
            ),
      ]..sort((a, b) => a.start.compareTo(b.start));
      final group = <UsageInterval>[];
      var end = dayStart;
      void close() {
        if (group.isEmpty) return;
        final start = group.first.start;
        sessions.add((
          source: source,
          start: start,
          end: end,
          used: combinedUsage(group),
          studied: outsidePasses(group, study).isEmpty,
          studyIds: [
            for (final p in studyPeriods)
              if (p.id != studying?.id &&
                  p.deviceId == deviceId &&
                  matchesSource(p.source, source) &&
                  p.end.isAfter(start) &&
                  p.start.isBefore(end))
                p.id,
          ],
        ));
        group.clear();
      }

      for (final piece in pieces) {
        if (group.isNotEmpty &&
            piece.start.difference(end) >= const Duration(minutes: 1)) {
          close();
        }
        group.add(piece);
        if (piece.end.isAfter(end)) end = piece.end;
      }
      close();
    }
    return sessions..sort((a, b) => a.start.compareTo(b.start));
  }

  /// Marks [source] from [start] to [end] on this device as study, within
  /// today and up to now, and never over the running period. Returns
  /// whether anything was marked.
  Future<bool> markStudy(String source, DateTime start, DateTime end) async {
    if (!_countedByStudySwitch(source)) return false;
    requireEarnedUnlocked('mark past use as study');
    final at = now;
    final (dayStart, dayEnd) = _utcDay(at);
    final from = start.isBefore(dayStart) ? dayStart : start.toUtc();
    var until = end.isAfter(at) ? at : end.toUtc();
    if (until.isAfter(dayEnd)) until = dayEnd;
    final active = studying;
    if (active != null &&
        matchesSource(active.source, source) &&
        until.isAfter(active.start)) {
      until = active.start;
    }
    if (!until.isAfter(from)) return false;
    await store.putStudyPeriods([
      StudyPeriod(
        id: _uuid.v4(),
        deviceId: deviceId,
        source: source,
        start: from,
        end: until,
      ),
    ], now: at);
    await _studyPeriodsChanged();
    return true;
  }

  /// Removes this device's ended study periods of today among [ids], here
  /// and, on the next sync, from the account.
  Future<void> undoStudy(Iterable<String> ids) async {
    final dayStart = accountDay(now, location).$1;
    final wanted = ids.toSet();
    final mine = {
      for (final p in studyPeriods)
        if (p.id != studying?.id &&
            p.deviceId == deviceId &&
            wanted.contains(p.id) &&
            p.end.isAfter(dayStart))
          p.id,
    };
    if (mine.isEmpty) return;
    await store.deleteStudyPeriods(mine);
    await _studyPeriodsChanged();
  }

  Future<void> _studyPeriodsChanged() async {
    studyPeriods = await store.studyPeriods();
    onSharedChange?.call();
    _studyChanged();
    requestForegroundCheck();
  }

  Future<void> _savePasses() async {
    await store.saveSetting(
      'unlock_passes',
      jsonEncode({
        for (final pass in passes.entries)
          pass.key: pass.value.toIso8601String(),
      }),
    );
    _schedulePassEnd();
  }

  /// Checks the front app again when the next pass ends, so its block
  /// comes back on time.
  void _schedulePassEnd() {
    _passTimer?.cancel();
    final ends = passes.values.where(now.isBefore).toList()..sort();
    if (ends.isEmpty || _disposed) return;
    _passTimer = Timer(
      ends.first.difference(now) + const Duration(seconds: 1),
      () {
        _changed();
        requestForegroundCheck();
        _schedulePassEnd();
      },
    );
  }

  /// A break: until then rules are off on this device, though their apps and
  /// sites still open only while earned minutes last.
  DateTime? breakUntil;
  static const breakLength = Duration(minutes: 15);

  bool get onBreak => breakUntil != null && now.isBefore(breakUntil!);

  bool get breaksOffered => unlockPause > 0 && !strictMode;

  bool get _pauseHolds =>
      unlockPause > 0 &&
      !strictMode &&
      !(_unlockedForChange != null && now.isBefore(_unlockedForChange!));

  /// Whether loosening something now first needs the unlock pause.
  bool get needsUnlockPause => _pauseHolds && blockingNow != null && !onBreak;

  /// Like [needsUnlockPause], for what [requireEarnedUnlocked] guards: also
  /// while no earned time is left, which a break does not change.
  bool get needsEarnedUnlockPause =>
      needsUnlockPause || (_pauseHolds && outOfEarnedTime);

  /// Why the unlock pause asks, as in "blocking is on during Lock hours".
  String get unlockPauseBecause =>
      (onBreak ? null : blockingNow) ??
      (outOfEarnedTime ? 'while no earned time is left' : 'right now');

  /// The last week of passed unlock pauses, newest first.
  List<UnlockRecord> unlocks = const [];

  /// Unlocks since the start of today.
  List<UnlockRecord> get unlocksToday {
    final today = accountDay(now, location).$1;
    return [
      for (final u in unlocks)
        if (!u.at.isBefore(today)) u,
    ];
  }

  Future<void> setUnlockPause(int seconds) async {
    if (!unlockPauses.contains(seconds)) {
      throw ArgumentError('Choose one of $unlockPauses seconds.');
    }
    if (seconds < unlockPause) {
      requireEarnedUnlocked('shorten the unlock pause');
    }
    await store.saveSetting('unlock_pause', '$seconds');
    unlockPause = seconds;
    _changed();
  }

  /// Records a passed unlock pause. Lets the change it was for go ahead, or
  /// with [takeBreak] turns blocking off on this device for [breakLength].
  Future<void> recordUnlock(
    String what,
    String reason, {
    bool takeBreak = false,
  }) async {
    final trimmed = reason.trim();
    if (trimmed.isEmpty) throw ArgumentError('Give a reason.');
    final at = now;
    await _logUnlock(at, what, trimmed);
    if (takeBreak) {
      breakUntil = at.add(breakLength);
      await store.saveSetting('break_until', breakUntil!.toIso8601String());
    } else {
      _unlockedForChange = at.add(const Duration(minutes: 2));
    }
    _changed();
    if (takeBreak) requestForegroundCheck();
  }

  Future<void> _logUnlock(DateTime at, String what, String reason) async {
    await _saveUnlocks([
      (at: at, what: what, reason: reason),
      ..._recentUnlocks(at),
    ]);
  }

  List<UnlockRecord> _recentUnlocks(DateTime at) => [
    for (final u in unlocks)
      if (at.difference(u.at) < unlocksKept) u,
  ];

  Future<void> _saveUnlocks(List<UnlockRecord> kept) async {
    await store.saveSetting(
      'unlock_log',
      jsonEncode([
        for (final u in kept)
          {'at': u.at.toIso8601String(), 'what': u.what, 'reason': u.reason},
      ]),
    );
    unlocks = List.unmodifiable(kept);
  }

  /// Ends a break early: blocking is back on now.
  Future<void> endBreak() async {
    breakUntil = null;
    await store.saveSetting('break_until', '');
    _changed();
    requestForegroundCheck();
  }

  Future<void> _loadUnlocks() async {
    unlockPause = int.tryParse(await store.setting('unlock_pause') ?? '') ?? 0;
    if (!unlockPauses.contains(unlockPause)) unlockPause = 0;
    breakUntil = DateTime.tryParse(await store.setting('break_until') ?? '');
    try {
      unlocks = List.unmodifiable([
        for (final u
            in jsonDecode(await store.setting('unlock_log') ?? '[]') as List)
          (
            at: DateTime.parse(u['at'] as String),
            what: u['what'] as String,
            reason: u['reason'] as String,
          ),
      ]);
    } on Object {
      unlocks = const [];
    }
    final recent = _recentUnlocks(now);
    if (recent.length < unlocks.length) await _saveUnlocks(recent);
    try {
      final saved =
          jsonDecode(await store.setting('unlock_passes') ?? '{}') as Map;
      passes = Map.unmodifiable({
        for (final pass in saved.entries)
          pass.key as String: DateTime.parse(pass.value as String),
      });
    } on Object {
      passes = const {};
    }
    _schedulePassEnd();
  }

  /// When the current Lock hours end, or null outside them.
  DateTime? get focusHoursEndsAt => lockSchedule.span(now, location)?.$2;

  /// Minute of the day the current Lock hours end, or null outside them.
  int? get focusHoursEnd {
    final end = focusHoursEndsAt;
    if (end == null) return null;
    final local = tz.TZDateTime.from(end, location);
    return local.hour * 60 + local.minute;
  }

  /// Minute of the day Lock hours next start today, or null if not today.
  int? get focusHoursNextStart => lockSchedule.nextStartToday(now, location);

  /// Light, dark or following the system, on this device only.
  ThemeMode themeMode = ThemeMode.system;
  String? budgetWarningsNotice;
  String _budgetWarningDay = '';
  final Set<String> _budgetWarnedRules = {};

  /// Notifications for these are optional ([budgetWarningsEnabled]).
  List<BudgetWarning> get budgetWarnings =>
      budgetWarningsEnabled ? nearLimits : const [];

  /// Rules at 80% of their daily limit, shown in the app whether or not
  /// notifications are on.
  List<BudgetWarning> get nearLimits => !trackingEnabled
      ? const []
      : nearBudgetWarnings(
          rules: rules,
          intervals: usage,
          now: now,
          location: location,
          study: _studyTime,
        );
  String? completionAlertsNotice;
  String? _alertKey;
  int _alertGeneration = 0;
  BrowserBridge? browserBridge;

  /// This installation's version, where the platform told it.
  String? appVersion;
  UpdateWatch? _updates;

  /// Null where something else updates Grindset, as on Google Play.
  UpdateWatch? get updates => _updates;
  set updates(UpdateWatch? watch) {
    _updates = watch;
    watch?.onChange = _changed;
    _checkForUpdate();
  }

  void _checkForUpdate() {
    // A storage failure here must not stop tracking.
    unawaited(_updates?.checkIfDue().catchError((Object _) {}));
  }

  ({String id, String source, DateTime start})? _webInterval;
  String? _webNativeId;
  DateTime? _lastWebObservation;
  final DateTime Function() _clock;
  final _uuid = const Uuid();
  Timer? _timer;
  bool _refreshing = false;
  bool _foregroundCheckPending = false;
  Completer<void>? _refreshDone;
  bool _resetting = false;
  bool accountDeleted = false;
  bool _disposed = false;
  int _ticks = 0;
  DateTime? _previousObservation;
  ({String id, String source, DateTime start})? _openInterval;
  DateTime get now => _clock().toUtc();

  /// What startup had to set aside because it could not be read.
  final List<String> startupNotices = [];

  static bool _knownZone(String name) {
    try {
      tz.getLocation(name);
      return true;
    } on Object {
      return false;
    }
  }

  T? _readSaved<T>(String what, T Function() read) {
    try {
      return read();
    } on Object {
      startupNotices.add('$what could not be read and was left out.');
      return null;
    }
  }

  static bool _sameSecond(DateTime a, DateTime b) =>
      a.millisecondsSinceEpoch ~/ 1000 == b.millisecondsSinceEpoch ~/ 1000;
  String deviceId = '';
  String? deviceName;
  String timezone = 'UTC';
  tz.Location get location => tz.getLocation(timezone);
  List<UsageInterval> usage = [];
  List<ActivityRule> rules = [];
  FocusSession? session;
  List<FocusSession> history = [];

  /// A focus session paused on this device. Its apps stay shut until it is
  /// resumed or ended.
  PausedFocus? pausedFocus;

  /// Whether a focus session runs or is paused: either way it blocks.
  bool get focusing => (session?.focusing(now) ?? false) || pausedFocus != null;
  List<FocusProfile> focusProfiles = [];
  String _appliedProfileId = '';
  bool windowsForegroundEventsActive = false;
  DateTime? runtimeCheckedAt;
  DateTime? lastVerifiedWindowsBlockAt;
  String? lastVerifiedWindowsBlockSource;

  FocusProfile? get selectedFocusProfile {
    final profile = focusProfiles
        .where((p) => p.id == _appliedProfileId)
        .firstOrNull;
    if (profile == null ||
        !profile.ruleIds.every((id) => rules.any((r) => r.id == id))) {
      return null;
    }
    return setEquals(
          profile.ruleIds,
          rules.where((r) => r.focusBlock).map((r) => r.id).toSet(),
        )
        ? profile
        : null;
  }

  int _focusMinutes = 25;
  int _breakMinutes = 5;
  int preferredMinutes(SessionPhase phase) =>
      phase == SessionPhase.focus ? _focusMinutes : _breakMinutes;
  bool trackingEnabled = false;
  bool accessGranted = false;
  bool backgroundTrackingRunning = false;
  bool androidBlockingEnabled = false;
  bool instantBlockingAvailable = false;
  bool instantBlockingEnabled = false;
  DateTime? _lastAndroidImport;
  String? trackingError;
  String? _notifiedTrackingError;
  String? blockedSource;
  String? blockMessage;
  bool _holdingWindowsBlock = false;
  Future<void> Function()? showBlock;

  /// Website logos, when the app was started with somewhere to keep them.
  SiteLogos? siteLogos;

  /// The logo of the first of [sources] that has a website, loading it in
  /// the background when needed.
  Uint8List? siteLogo(Iterable<String> sources) {
    final logos = siteLogos;
    if (logos == null) return null;
    for (final source in sources) {
      final host = logoHost(source);
      if (host == null) continue;
      final logo = logos.cached(host);
      if (logo == null) {
        unawaited(
          logos.load(host).then((value) {
            if (value != null) _changed();
          }),
        );
      }
      return logo;
    }
    return null;
  }

  /// Installed app names and icons for display, keyed by source.
  final Map<String, ({String label, Uint8List icon})> appDetails = {};
  final Set<String> _requestedAppDetails = {};

  /// Loads names and icons for this device's apps not yet requested.
  void requestAppDetails(Iterable<String> sources) {
    final prefix = tracker.isAndroid
        ? 'android:'
        : tracker.isWindows
        ? 'windows:'
        : null;
    if (prefix == null) return;
    final missing = sources
        .where((s) => s.startsWith(prefix))
        .map((s) => prefix == 'windows:' ? s.toLowerCase() : s)
        .where(_requestedAppDetails.add)
        .toList();
    if (missing.isEmpty) return;
    final ids = [for (final s in missing) s.substring(prefix.length)];
    unawaited(
      (prefix == 'android:'
              ? tracker.androidAppDetails(ids)
              : tracker.windowsAppDetails(ids))
          .then((details) {
            for (final MapEntry(:key, :value) in details.entries) {
              final source = '$prefix$key';
              appDetails[source] = primarySource(source) == source
                  ? value
                  : (label: sourceName(source), icon: value.icon);
            }
            if (details.isNotEmpty) _changed();
          })
          .catchError((Object _) {
            _requestedAppDetails.removeAll(missing);
          }),
    );
  }

  Future<bool> Function(ForegroundApp app)? restrictWindowsApp;
  VoidCallback? onSharedChange;

  Future<void> initialize({
    String initialTimezone = 'UTC',
    bool poll = true,
  }) async {
    deviceId = await store.setting('device_id') ?? _uuid.v4();
    await store.saveSetting('device_id', deviceId);
    final savedDeviceName = (await store.setting('device_name'))?.trim();
    deviceName = savedDeviceName == null || savedDeviceName.isEmpty
        ? null
        : savedDeviceName;
    startupNotices.clear();
    timezone = await store.setting('timezone') ?? initialTimezone;
    try {
      tz.getLocation(timezone);
    } on Object {
      final unknown = timezone;
      timezone = _knownZone(initialTimezone) ? initialTimezone : 'UTC';
      startupNotices.add(
        'The saved timezone "$unknown" is not known, so $timezone is used. '
        'Check it in Settings.',
      );
    }
    await store.saveSetting('timezone', timezone);
    trackingEnabled = await store.setting('tracking_enabled') == 'true';
    _focusMinutes =
        (int.tryParse(await store.setting('preset_focus') ?? '') ?? 25).clamp(
          1,
          1440,
        );
    _breakMinutes =
        (int.tryParse(await store.setting('preset_rest') ?? '') ?? 5).clamp(
          1,
          1440,
        );
    await _repairFocusFlags();
    await _repairEarnedFlags();
    rules = await store.rules();
    final profiles = await store.setting('focus_profiles');
    focusProfiles = profiles == null
        ? []
        : _readSaved(
                'Focus profiles',
                () => (jsonDecode(profiles) as List)
                    .map(
                      (p) => FocusProfile.fromJson(
                        Map<String, dynamic>.from(p as Map),
                      ),
                    )
                    .toList(),
              ) ??
              [];
    _appliedProfileId = await store.setting('active_focus_profile') ?? '';
    final active = await store.setting('active_session');
    if (active != null) {
      session = _readSaved(
        'The running focus session',
        () => FocusSession.fromJson(jsonDecode(active) as Map<String, dynamic>),
      );
    }
    final paused = await store.setting('paused_focus');
    if (paused != null) {
      pausedFocus = _readSaved(
        'The paused focus session',
        () => PausedFocus.fromJson(jsonDecode(paused) as Map<String, dynamic>),
      );
    }
    final rows = await store.customSelect('SELECT value FROM sessions').get();
    var skippedSessions = 0;
    history = [
      for (final r in rows)
        ?() {
          try {
            return FocusSession.fromJson(
              jsonDecode(r.read<String>('value')) as Map<String, dynamic>,
            );
          } on Object {
            skippedSessions++;
            return null;
          }
        }(),
    ];
    if (skippedSessions > 0) {
      startupNotices.add(
        '$skippedSessions saved focus sessions could not be read and were left out.',
      );
    }
    themeMode =
        ThemeMode.values.asNameMap()[await store.setting('theme')] ??
        ThemeMode.system;
    lockSchedule = await _loadLockSchedule();
    focusHoursSaved = await _loadFocusHoursSaved();
    strictMode = await store.setting('strict_mode') == 'true';
    await _loadEarnedTime();
    await _loadUnlocks();
    await _loadStudy();
    _lastAndroidImport = DateTime.tryParse(
      await store.setting('android_imported_until') ?? '',
    );
    if (tracker.isAndroid) {
      tracker.bindAndroidActions(
        onDismiss: dismissBlock,
        onStopped: () => disableTracking(notifyNative: false),
        onForegroundChanged: requestForegroundCheck,
        onPassRequested: (source) {
          if (canAskForPass(source)) {
            requestPassFor(source);
          }
        },
        onStudyRequested: (start, source) => start
            ? source == null
                  ? Future<void>.value()
                  : startStudy(source)
            : endStudy(),
        onActivityCreated: () async =>
            await completionAlerts?.activityCreated(),
      );
      try {
        await _adoptAndroidStatus(
          await tracker.initializeAndroidTracking(trackingEnabled),
        );
      } catch (error) {
        trackingError = 'Android background runtime unavailable: $error';
      }
      showBlock = () async {
        final source = blockedSource;
        if (source != null) {
          final span = blockSpan(source);
          await tracker.showAndroidBlock(
            source,
            blockMessage ?? 'An activity rule is active.',
            askAi: canAskForPass(source),
            name: appDetails[source]?.label ?? sourceName(source),
            label: span?.label,
            from: span?.from,
            until: span?.until,
          );
        }
      };
    }
    budgetWarningsEnabled =
        await store.setting('budget_warnings_enabled') == 'true';
    _budgetWarningDay = await store.setting('budget_warning_day') ?? '';
    final warned = await store.setting('budget_warning_rules');
    if (warned != null) {
      try {
        _budgetWarnedRules.addAll((jsonDecode(warned) as List).cast<String>());
      } on Object {
        _budgetWarnedRules.clear();
      }
    }
    completionAlertsEnabled =
        await store.setting('completion_alerts_enabled') != 'false';
    blockWarningsEnabled =
        await store.setting('block_warnings_enabled') != 'false';
    breaksBetweenSessions =
        await store.setting('session_breaks_enabled') != 'false';
    await _updateCompletionAlerts();
    await _loadSharedRevisions();
    await reloadUsage();
    // People who set Grindset up before onboarding existed skip it.
    onboarded =
        await store.setting('onboarded') == 'true' ||
        trackingEnabled ||
        rules.isNotEmpty ||
        await store.setting('cloud_owner') != null;
    _studyTipShown = await store.setting('study_tip_shown') == 'true';
    if (tracker.isWindows) {
      tracker.onWindowsStudyHotkey = () =>
          unawaited(studyHotkeyPressed().catchError((Object _) {}));
      tracker.bindWindowsForeground(requestForegroundCheck);
      final watching = await tracker.setWindowsForegroundWatch(trackingEnabled);
      windowsForegroundEventsActive = trackingEnabled && watching;
      await _setStudyHotkey(trackingEnabled);
      if (!watching) {
        throw StateError(
          'Windows foreground restriction monitoring is unavailable.',
        );
      }
    }
    if (poll) {
      await refresh();
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(refresh()),
      );
    }
  }

  Future<void> reloadUsage() => _reloadUsage(alwaysNotify: true);

  Future<void> _reloadUsage({bool alwaysNotify = false}) async {
    final (start, _) = accountDay(now, location);
    final recorded = await store.usage(from: start);
    final nextPasses = await store.aiPasses();
    final nextStudy = await store.studyPeriods();
    final changed =
        alwaysNotify ||
        !_sameUsage(usage, recorded) ||
        !_samePasses(aiPasses, nextPasses) ||
        !_sameStudy(studyPeriods, nextStudy);
    aiPasses = nextPasses;
    studyPeriods = nextStudy;
    usage = recorded;
    if (changed) _changed();
  }

  static bool _sameUsage(List<UsageInterval> a, List<UsageInterval> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].end != b[i].end) return false;
    }
    return true;
  }

  static bool _samePasses(List<AiPass> a, List<AiPass> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].end != b[i].end) return false;
    }
    return true;
  }

  static bool _sameStudy(List<StudyPeriod> a, List<StudyPeriod> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].end != b[i].end) return false;
    }
    return true;
  }

  Future<void> _loadSharedRevisions() async {
    final rows = await store
        .customSelect("SELECT id,revision FROM sync_entities WHERE kind='rule'")
        .get();
    _ruleRevisions.clear();
    for (final row in rows) {
      _ruleRevisions[row.read<String>('id')] = row.read<int>('revision');
    }
  }

  Future<void> reloadSharedState() async {
    if (_disposed || _resetting) return;
    await store.transaction(() async {
      rules = await store.rules();
      final savedDeviceName = (await store.setting('device_name'))?.trim();
      deviceName = savedDeviceName == null || savedDeviceName.isEmpty
          ? null
          : savedDeviceName;
      timezone = await store.setting('timezone') ?? timezone;
      tz.getLocation(timezone);
      lockSchedule = await _loadLockSchedule();
      focusHoursSaved = await _loadFocusHoursSaved();
      strictMode = await store.setting('strict_mode') == 'true';
      await _loadEarnedTime();
      final active = await store.setting('active_session');
      if (active == null) {
        session = null;
      } else {
        try {
          session = FocusSession.fromJson(
            jsonDecode(active) as Map<String, dynamic>,
          );
        } on Object {
          session = null;
        }
      }
      final paused = await store.setting('paused_focus');
      if (paused == null) {
        pausedFocus = null;
      } else {
        try {
          pausedFocus = PausedFocus.fromJson(
            jsonDecode(paused) as Map<String, dynamic>,
          );
        } on Object {
          pausedFocus = null;
        }
      }
      final rows = await store.customSelect('SELECT value FROM sessions').get();
      history = [
        for (final r in rows)
          ?() {
            try {
              return FocusSession.fromJson(
                jsonDecode(r.read<String>('value')) as Map<String, dynamic>,
              );
            } on Object {
              return null;
            }
          }(),
      ];
      await _loadSharedRevisions();
    });
    if (_disposed || _resetting) return;
    await _updateCompletionAlerts();
    if (_disposed || _resetting) return;
    await reloadUsage();
  }

  Future<void> setDeviceName(String name) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 120) {
      throw ArgumentError('Choose a device name between 1 and 120 characters.');
    }
    await store.transaction(() async {
      await store.saveSetting('device_name', trimmed);
      await store.saveSetting('device_name_pending', 'true');
    });
    deviceName = trimmed;
    _changed();
    onSharedChange?.call();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await store.saveSetting('theme', mode.name);
    themeMode = mode;
    _changed();
  }

  Future<void> setBudgetWarningsEnabled(bool enabled) async {
    await store.saveSetting('budget_warnings_enabled', '$enabled');
    budgetWarningsEnabled = enabled;
    budgetWarningsNotice = null;
    _changed();
    if (enabled && completionAlerts != null) {
      try {
        await completionAlerts!.requestPermission(exactAlarm: false);
      } catch (error) {
        budgetWarningsNotice =
            'System warnings unavailable; on-screen warnings remain: $error';
      }
    }
    if (tracker.isWindows) {
      requestForegroundCheck();
    } else {
      await refresh();
    }
    _changed();
  }

  Future<void> _checkBudgetWarnings() async {
    if (!budgetWarningsEnabled || !trackingEnabled || _resetting || _disposed) {
      return;
    }
    try {
      final day = accountDay(now, location).$1.toIso8601String();
      if (_budgetWarningDay != day) {
        _budgetWarningDay = day;
        _budgetWarnedRules.clear();
      }
      final warnings = budgetWarnings
          .where((w) => !_budgetWarnedRules.contains(w.ruleId))
          .toList();
      if (warnings.isEmpty) return;
      _budgetWarnedRules.addAll(warnings.map((w) => w.ruleId));
      await store.transaction(() async {
        await store.saveSetting('budget_warning_day', day);
        await store.saveSetting(
          'budget_warning_rules',
          jsonEncode(_budgetWarnedRules.toList()),
        );
      });
      if (!budgetWarningsEnabled || !trackingEnabled || _disposed) return;
      budgetWarningsNotice = await completionAlerts?.showBudgetWarnings(
        warnings,
        enabled: () =>
            budgetWarningsEnabled &&
            trackingEnabled &&
            !_disposed &&
            !_resetting,
      );
    } catch (error) {
      budgetWarningsNotice =
          'System warnings unavailable; on-screen warnings remain: $error';
    }
  }

  Future<void> setBlockWarningsEnabled(bool enabled) async {
    await store.saveSetting('block_warnings_enabled', '$enabled');
    blockWarningsEnabled = enabled;
    _changed();
  }

  /// How soon before a block the notice comes.
  static const blockWarningLead = Duration(minutes: 2);

  /// Approaches already told about, until they no longer matter.
  final Map<String, DateTime> _blockWarned = {};

  ({
    Object usage,
    int count,
    Object study,
    String? studying,
    Object rules,
    DateTime day,
  })?
  _dailyUsedKey;
  final Map<String, Duration> _dailyUsed = {};

  /// [rule]'s time toward its daily limit, worked out again only when usage
  /// is reloaded or a new day starts, not every second.
  Duration _dailyUsedBy(ActivityRule rule) {
    final key = (
      usage: usage,
      count: usage.length,
      study: studyPeriods,
      studying: studying?.id,
      rules: rules,
      day: accountDay(now, location).$1,
    );
    if (key != _dailyUsedKey) {
      _dailyUsedKey = key;
      _dailyUsed.clear();
    }
    return _dailyUsed[rule.id] ??= ruleUsage(rule);
  }

  /// Whether a focus session shuts [rule]'s apps. A rule a focus profile left
  /// out stays open, whatever its limits and times.
  bool shutsDuringFocus(ActivityRule rule) => rule.focusBlock;

  /// When [source], open now, gets blocked within [blockWarningLead] if it
  /// stays in use, and why. Null when it does not, or is blocked already.
  UpcomingBlock? upcomingBlockFor(String source) {
    final covering = [
      for (final rule in rules)
        if (rule.sources.any((s) => matchesSource(s, source))) rule,
    ];
    if (covering.isEmpty || restrictionForSource(source) != null) return null;
    final gated = earnedTimeEnabled && covering.any((r) => r.gatesEarnedTime);
    final current = session;
    DateTime? focusUntil;
    if (covering.any(shutsDuringFocus)) {
      if (current != null && current.focusing(now)) {
        focusUntil = current.end;
      } else if (pausedFocus != null) {
        focusUntil = now.add(const Duration(days: 1));
      }
    }
    final active = studying;
    final earned = gated ? _earnedStatus() : null;
    return upcomingBlock(
      now: now,
      location: location,
      rules: covering,
      used: _dailyUsedBy,
      lockHours: lockSchedule,
      earnedLeft: earned == null
          ? null
          : Duration(minutes: earned.earned) - earned.used,
      passUntil: passUntil(source),
      breakUntil: onBreak && !strictMode ? breakUntil : null,
      focusUntil: focusUntil,
      studying: active != null && matchesSource(active.source, source),
      horizon: blockWarningLead,
    );
  }

  /// Tells once per approach when an app or site in [front] is about to be
  /// blocked. Earned minutes and daily limits count as told until their time
  /// left is above [blockWarningLead] again.
  void _checkBlockWarnings(List<String>? front) {
    final alerts = completionAlerts;
    if (alerts == null ||
        front == null ||
        !blockWarningsEnabled ||
        !trackingEnabled ||
        _disposed ||
        _resetting) {
      return;
    }
    final at = now;
    _blockWarned.removeWhere((_, until) => !until.isAfter(at));
    final dayEnd = accountDay(at, location).$2;
    final day = accountDay(at, location).$1.toIso8601String();
    ({UpcomingBlock block, String source, String key})? first;
    for (final source in front.toSet()) {
      if (_studyIgnored.contains(source)) continue;
      final block = upcomingBlockFor(source);
      _rearmBlockWarnings(source, day);
      if (block == null) continue;
      final key = switch (block.cause) {
        BlockCause.earned => 'earned:$day',
        BlockCause.dailyLimit => 'limit:${block.ruleId}:$day',
        BlockCause.pass => 'pass:${block.at.toIso8601String()}',
        _ =>
          '${block.cause.name}:${block.ruleId ?? ''}:'
              '${block.at.toIso8601String()}',
      };
      if (first == null || block.at.isBefore(first.block.at)) {
        first = (block: block, source: source, key: key);
      }
    }
    if (first == null || _blockWarned.containsKey(first.key)) return;
    final block = first.block;
    _blockWarned[first.key] = switch (block.cause) {
      BlockCause.earned || BlockCause.dailyLimit => dayEnd,
      _ => block.at,
    };
    unawaited(
      alerts
          .showBlockWarning(
            block.title(_studyName(first.source), at),
            block.body(location),
          )
          .catchError((Object _) => false),
    );
  }

  /// Forgets a told approach once the time left for it is above
  /// [blockWarningLead] again: more focus, or a higher limit.
  void _rearmBlockWarnings(String source, String day) {
    if (_blockWarned.isEmpty) return;
    final covering = [
      for (final rule in rules)
        if (rule.sources.any((s) => matchesSource(s, source))) rule,
    ];
    if (covering.isEmpty) return;
    if (_blockWarned.containsKey('earned:$day') &&
        earnedTimeEnabled &&
        covering.any((r) => r.gatesEarnedTime)) {
      final earned = _earnedStatus();
      if (Duration(minutes: earned.earned) - earned.used > blockWarningLead) {
        _blockWarned.remove('earned:$day');
      }
    }
    for (final rule in covering) {
      final minutes = rule.minutesOn(now, location);
      final key = 'limit:${rule.id}:$day';
      if (minutes == null || !_blockWarned.containsKey(key)) continue;
      if (Duration(minutes: minutes) - _dailyUsedBy(rule) > blockWarningLead) {
        _blockWarned.remove(key);
      }
    }
  }

  Future<void> setCompletionAlertsEnabled(bool enabled) async {
    final alerts = completionAlerts;
    if (alerts == null) {
      throw StateError('Completion alerts require Windows or Android.');
    }
    await store.saveSetting('completion_alerts_enabled', '$enabled');
    completionAlertsEnabled = enabled;
    if (enabled) {
      try {
        await alerts.requestPermission();
      } catch (error) {
        completionAlertsNotice =
            'Could not request notification permission: $error';
        _changed();
        return;
      }
    }
    await _updateCompletionAlerts(force: true);
  }

  Future<void> _updateCompletionAlerts({bool force = false}) async {
    final alerts = completionAlerts;
    if (alerts == null) return;
    final active = session;
    final focused = active != null && active.phase == SessionPhase.focus
        ? _focusDoneText(active)
        : null;
    final key =
        '$completionAlertsEnabled:${active?.id}:${active?.end.microsecondsSinceEpoch}:${pausedFocus != null}:$breaksBetweenSessions:$focused';
    if (!force && key == _alertKey) return;
    _alertKey = key;
    final generation = ++_alertGeneration;
    String? notice;
    try {
      notice = await alerts.synchronize(
        enabled: completionAlertsEnabled,
        session: active,
        paused: pausedFocus != null && !(active?.running(now) ?? false),
        focused: focused,
        offerBreak: breaksBetweenSessions,
      );
    } catch (error) {
      notice = 'Completion alerts are unavailable: $error';
      _alertKey = null;
    }
    if (!_disposed && generation == _alertGeneration) {
      completionAlertsNotice = notice;
      _changed();
    }
  }

  /// Time per app or site over the last 7 days on all devices, most first,
  /// and which of them this device used.
  Future<({List<({String source, Duration duration})> all, Set<String> here})>
  recentUse() async {
    final from = now.subtract(const Duration(days: 7));
    final rows = await store.usage(from: from);
    final bySource = <String, List<UsageInterval>>{};
    for (final row in rows) {
      (bySource[row.source] ??= []).add(row);
    }
    return (
      all: [
        for (final MapEntry(:key, :value) in bySource.entries)
          (source: key, duration: combinedUsage(value, from: from, until: now)),
      ]..sort((a, b) => b.duration.compareTo(a.duration)),
      here: {
        for (final row in rows)
          if (row.deviceId == deviceId) row.source,
      },
    );
  }

  Duration deviceUsage(String id) => combinedUsage(
    usage.where((i) => i.deviceId == id),
    from: accountDay(now, location).$1,
    until: now,
  );

  /// Today's time toward [rule]'s daily limit: study time is left out.
  Duration ruleUsage(ActivityRule rule) => combinedUsage(
    outsidePasses(usageOf(rule, usage), _studyTime),
    from: accountDay(now, location).$1,
    until: now,
  );
  Duration get focusedToday =>
      focusedBetween(history, accountDay(now, location).$1, now);

  /// What the alert at [active]'s end says: the whole session's focus, with
  /// the parts before a pause, and the earned minutes it brings.
  String _focusDoneText(FocusSession active) {
    final parts = history.where((s) => s.rootId == active.rootId);
    final total = [
      active,
      ...parts.where((s) => s.id != active.id),
    ].fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));
    final text = '${(total.inSeconds / 60).round()} min focused.';
    if (!earnedTimeEnabled || _gatingRules.isEmpty) return text;
    final dayStart = accountDay(active.end, location).$1;
    final others = history.where((s) => s.rootId != active.rootId);
    final per = focusPerEarnedMinute;
    final earned =
        focusedBetween(
              [...others, ...parts, active],
              dayStart,
              active.end,
            ).inMinutes ~/
            per -
        focusedBetween(others, dayStart, active.end).inMinutes ~/ per;
    return earned < 1 ? text : '$text You earned $earned min.';
  }

  Future<void> setBreaksBetweenSessions(bool enabled) async {
    await store.saveSetting('session_breaks_enabled', '$enabled');
    breaksBetweenSessions = enabled;
    _changed();
    await _updateCompletionAlerts();
  }

  /// A button on the timer's notice asked for [phase]: starts it at once
  /// with the usual length. Returns false, starting nothing, while a session
  /// runs or is paused.
  Future<bool> startFromNotice(SessionPhase phase) async {
    if (_disposed || (session?.running(now) ?? false) || pausedFocus != null) {
      return false;
    }
    await startSession(Duration(minutes: preferredMinutes(phase)), phase);
    return true;
  }

  /// Whether to ask, once, for what Android needs to tell when the timer
  /// ends, before the first focus session that needs it.
  Future<bool> shouldAskTimerPermission() async {
    final alerts = completionAlerts;
    if (alerts == null || !alerts.android || !completionAlertsEnabled) {
      return false;
    }
    if (await store.setting('timer_permission_asked') == 'true') return false;
    try {
      return await alerts.permissionMissing();
    } catch (_) {
      return false;
    }
  }

  /// Remembers the answer; with [allow], asks Android for the permissions.
  Future<void> answerTimerPermission({required bool allow}) async {
    await store.saveSetting('timer_permission_asked', 'true');
    if (!allow) return;
    try {
      await completionAlerts?.requestPermission();
    } catch (error) {
      completionAlertsNotice =
          'Could not request notification permission: $error';
      _changed();
      return;
    }
    await _updateCompletionAlerts(force: true);
  }

  Future<void> setPreferredMinutes(SessionPhase phase, int minutes) async {
    if (minutes < 1 || minutes > 1440) {
      throw ArgumentError('Choose 1 to 1440 minutes.');
    }
    await store.saveSetting('preset_${phase.name}', '$minutes');
    if (phase == SessionPhase.focus) {
      _focusMinutes = minutes;
    } else {
      _breakMinutes = minutes;
    }
    _changed();
  }

  /// Starts a session now, or at [due] when that has already passed. One that
  /// would be over by now is saved as finished.
  Future<void> startSession(
    Duration duration,
    SessionPhase phase, {
    DateTime? due,
  }) async {
    if (duration <= Duration.zero || duration > const Duration(days: 1)) {
      throw ArgumentError('Choose a duration between one second and 24 hours.');
    }
    if (session?.running(now) ?? false) {
      throw StateError('End the active session first.');
    }
    if (pausedFocus != null) {
      throw StateError('Resume or end the paused session first.');
    }
    final current = now;
    final started = due != null && due.isBefore(current) ? due : current;
    final next = FocusSession(
      id: _uuid.v4(),
      phase: phase,
      start: started,
      end: started.add(duration),
      label: phase == SessionPhase.focus
          ? selectedFocusProfile?.name ?? 'Deep work'
          : 'Take a breath',
    );
    await _saveSession(next, presetMinutes: duration.inMinutes.clamp(1, 1440));
  }

  Future<void> endSession() async {
    final active = session;
    if (active == null && pausedFocus == null) return;
    if (strictMode && focusing) {
      throw StrictModeLocked(
        'Strict mode: this focus session runs to the end.',
      );
    }
    if (focusing && needsUnlockPause) {
      throw UnlockPauseNeeded('end this focus session early');
    }
    if (active == null || !active.running(now)) return _endPaused(active);
    // An immediate stop must still produce a positive, valid interval.
    if (!now.isAfter(active.start)) return;
    await _saveSession(active.finish(now));
  }

  Future<void> _endPaused(FocusSession? active) async {
    await store.transaction(() async {
      await store.customStatement(
        "DELETE FROM settings WHERE key='paused_focus'",
      );
      if (active != null) await sharedState.rememberSettledPause(active.id);
      await sharedState.queue('focus', 'active', active?.toJson());
    });
    pausedFocus = null;
    _changed();
    onSharedChange?.call();
    await _updateCompletionAlerts();
  }

  /// How long a focus session may stay paused before it ends by itself.
  static const pauseLimit = Duration(minutes: 15);

  /// Ends a session paused for [pauseLimit] or longer, in strict mode too.
  /// Its part before the pause stays in history.
  Future<void> _endLongPause() async {
    final part = session;
    if (pausedFocus == null || part == null || part.running(now)) return;
    if (now.isBefore(part.end.add(pauseLimit))) return;
    await _endPaused(part);
  }

  /// Stops the running focus session's clock. What it blocks stays shut, so
  /// strict mode and the unlock pause allow it. It ends after [pauseLimit].
  Future<void> pauseSession() async {
    final at = now;
    final active = session;
    if (active == null || !active.focusing(at)) {
      throw StateError('No focus session is running.');
    }
    if (!at.isAfter(active.start)) return;
    final left = active.remaining(at);
    if (left <= Duration.zero) return;
    await _saveSession(
      active.finish(at),
      paused: PausedFocus(
        id: active.rootId,
        label: active.label,
        left: left,
      ),
    );
  }

  /// Goes on with the paused focus session, as a new part for the time left.
  Future<void> resumeSession() async {
    final paused = pausedFocus;
    if (paused == null) return;
    if (session?.running(now) ?? false) {
      throw StateError('End the active session first.');
    }
    final started = now;
    await _saveSession(
      FocusSession(
        id: '${paused.id}+${_uuid.v4()}',
        phase: SessionPhase.focus,
        start: started,
        end: started.add(paused.left),
        label: paused.label,
      ),
    );
  }

  Future<void> _saveSession(
    FocusSession next, {
    int? presetMinutes,
    PausedFocus? paused,
  }) async {
    final settled = pausedFocus == null ? null : session;
    await store.transaction(() async {
      if (presetMinutes != null) {
        await store.saveSetting('preset_${next.phase.name}', '$presetMinutes');
      }
      if (paused != null) {
        await store.saveSetting('paused_focus', jsonEncode(paused.toJson()));
      } else {
        await store.customStatement(
          "DELETE FROM settings WHERE key='paused_focus'",
        );
        if (settled != null) await sharedState.rememberSettledPause(settled.id);
      }
      await store.saveSetting('active_session', jsonEncode(next.toJson()));
      await sharedState.queue('focus', 'active', {
        ...next.toJson(),
        if (paused != null) 'paused_left_ms': paused.left.inMilliseconds,
      });
      await sharedState.queue('session', next.id, next.toJson());
      await store.customStatement(
        'INSERT INTO sessions(id,value) VALUES (?,?) ON CONFLICT(id) DO UPDATE SET value=excluded.value',
        [next.id, jsonEncode(next.toJson())],
      );
    });
    if (presetMinutes != null) {
      if (next.phase == SessionPhase.focus) {
        _focusMinutes = presetMinutes;
      } else {
        _breakMinutes = presetMinutes;
      }
    }
    session = next;
    pausedFocus = paused;
    history = [...history.where((s) => s.id != next.id), next];
    _changed();
    onSharedChange?.call();
    await _updateCompletionAlerts();
  }

  Future<void> saveFocusProfile(FocusProfile profile) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    if (!profile.ruleIds.every((id) => rules.any((r) => r.id == id))) {
      throw StateError('A rule was removed. Review this profile.');
    }
    if (focusProfiles.any(
      (p) =>
          p.id != profile.id &&
          p.name.toLowerCase() == profile.name.toLowerCase(),
    )) {
      throw StateError('A profile with this name already exists.');
    }
    final next = [...focusProfiles.where((p) => p.id != profile.id), profile];
    await store.saveSetting(
      'focus_profiles',
      jsonEncode(next.map((p) => p.toJson()).toList()),
    );
    focusProfiles = next;
    _changed();
  }

  Future<void> deleteFocusProfile(String id) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    final next = focusProfiles.where((p) => p.id != id).toList();
    await store.transaction(() async {
      await store.saveSetting(
        'focus_profiles',
        jsonEncode(next.map((p) => p.toJson()).toList()),
      );
      if (_appliedProfileId == id) {
        await store.saveSetting('active_focus_profile', '');
      }
    });
    focusProfiles = next;
    if (_appliedProfileId == id) _appliedProfileId = '';
    _changed();
  }

  Future<void> applyFocusProfile(String id) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    requireUnlocked('switch focus profiles');
    final profile = focusProfiles.where((p) => p.id == id).firstOrNull;
    if (profile == null) throw StateError('Profile no longer exists.');
    await store.transaction(() async {
      final current = await store.rules();
      if (!profile.ruleIds.every((id) => current.any((r) => r.id == id))) {
        throw StateError(
          'A rule was removed. Edit this profile before using it.',
        );
      }
      final next = [
        for (final rule in current)
          ActivityRule.fromJson({
            ...rule.toJson(),
            'focus_block': profile.ruleIds.contains(rule.id),
            // Shared by every device, so not a profile's to change.
            'earned_block': rule.gatesEarnedTime,
          }),
      ];
      await store.saveRules(next);
      for (final rule in next) {
        await sharedState.rememberFocusFlag(rule);
      }
      await store.saveSetting('active_focus_profile', id);
    });
    rules = await store.rules();
    _appliedProfileId = id;
    if (blockedSource != null && restrictionForSource(blockedSource!) == null) {
      dismissBlock();
    }
    _changed();
    if (tracker.isWindows) {
      requestForegroundCheck();
    } else {
      await refresh();
    }
  }

  /// Up to 1.6.20, rules that came from the account arrived not blocking
  /// while focusing, unlike rules made on the device. Once, those never
  /// chosen here are switched on; choices made here are kept.
  Future<void> _repairFocusFlags() async {
    if (await store.setting('focus_flags_repaired') == 'true') return;
    await store.transaction(() async {
      final flags = Map<String, dynamic>.from(
        jsonDecode(await store.setting('focus_flags') ?? '{}') as Map,
      );
      final current = await store.rules();
      final next = [
        for (final rule in current)
          rule.focusBlock || flags.containsKey(rule.id)
              ? rule
              : ActivityRule.fromJson({...rule.toJson(), 'focus_block': true}),
      ];
      await store.saveRules(next);
      for (final rule in next) {
        await sharedState.rememberFocusFlag(rule);
      }
      await store.saveSetting('focus_flags_repaired', 'true');
    });
  }

  /// Up to 1.11.0, a focus profile also changed which rules need earned time,
  /// on this device only, and rules last saved before 1.8.0 took it from this
  /// device's focus choice. Once, each gets back what the account says or,
  /// where it says nothing, a fixed answer.
  Future<void> _repairEarnedFlags() async {
    if (await store.setting('earned_flags_repaired') == 'true') return;
    await store.transaction(() async {
      final usedProfile = await store.setting('active_focus_profile') != null;
      final next = <ActivityRule>[];
      for (final rule in await store.rules()) {
        final shared = await sharedState.latest('rule', rule.id);
        next.add(
          ActivityRule.fromJson({
            ...rule.toJson(),
            'earned_block':
                shared?['earned_block'] ?? (rule.blocks || usedProfile),
          }),
        );
      }
      await store.saveRules(next);
      await store.saveSetting('earned_flags_repaired', 'true');
    });
  }

  Future<void> checkTrackingHealth() async {
    await _refreshDone?.future;
    await refresh();
  }

  /// Saves [rule]. An edit passes the rule as it was [opened], and its
  /// [baseRevision] then.
  Future<void> saveRule(
    ActivityRule rule, {
    int? baseRevision,
    ActivityRule? opened,
  }) async {
    final old = rules.where((r) => r.id == rule.id).firstOrNull;
    if (old != null && !isStricter(old, rule)) {
      old.gatesEarnedTime
          ? requireEarnedUnlocked('loosen a rule')
          : requireUnlocked('loosen a rule');
    }
    var saved = ActivityRule.fromJson({
      ...rule.toJson(),
      'earned_block': rule.gatesEarnedTime,
    });
    await store.transaction(() async {
      final current = await store.rules();
      final previous = current.where((r) => r.id == saved.id).firstOrNull;
      final moments = await sharedState.momentsFor(saved);
      saved = withCountedFrom(saved, moments);
      final changed =
          previous == null ||
          jsonEncode(SharedState.sharedRule(previous)) !=
              jsonEncode(SharedState.sharedRule(saved));
      if (changed) saved = withCountedFrom(saved, recentMoments(moments, now));
      await sharedState.saveRules([
        ...current.where((r) => r.id != saved.id),
        saved,
      ]);
      await sharedState.rememberFocusFlag(saved);
      if (changed) {
        await sharedState.queue(
          'rule',
          saved.id,
          SharedState.sharedRule(saved),
          baseRevision: opened == null || baseRevision == null
              ? baseRevision
              : await sharedState.editRevision(opened, baseRevision),
        );
      }
    });
    rules = await store.rules();
    _changed();
    onSharedChange?.call();
    await _updateCompletionAlerts();
  }

  Future<void> deleteRule(String id) async {
    final rule = rules.where((r) => r.id == id).firstOrNull;
    rule?.gatesEarnedTime ?? false
        ? requireEarnedUnlocked('delete a rule')
        : requireUnlocked('delete a rule');
    await store.transaction(() async {
      await sharedState.saveRules([
        for (final r in await store.rules())
          if (r.id != id) r,
      ]);
      await sharedState.queue('rule', id, null);
    });
    rules = await store.rules();
    _changed();
    onSharedChange?.call();
    await _updateCompletionAlerts();
  }

  Future<LockSchedule> _loadLockSchedule() async {
    final schedules = await store.setting('focus_hours');
    final events = await store.setting('focus_hours_events');
    final skips = await store.setting('focus_hours_skips');
    return LockSchedule(
      schedules: schedules == null ? const [] : decodeFocusHours(schedules),
      events: events == null ? const [] : decodeLockEvents(events),
      skips: skips == null ? const [] : decodeScheduleSkips(skips),
    );
  }

  Future<List<ScheduleWindow>> _loadFocusHoursSaved() async {
    if (focusHours.isNotEmpty) return focusHours;
    final saved = await store.setting('focus_hours_saved');
    return saved == null ? const [] : decodeFocusHours(saved);
  }

  /// Saves Lock hours here and for the account's other devices. Without weekly
  /// blocks and one-off [events] they are off.
  Future<void> setFocusHours(
    List<ScheduleWindow> windows, {
    List<LockEvent> events = const [],
    List<ScheduleSkip> skips = const [],
  }) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    final next = LockSchedule(
      schedules: windows,
      events: events,
      skips: windows.isEmpty ? const [] : skips,
    ).pruneExpired(now, location);
    if (next.schedules.length > LockSchedule.maxSchedules) {
      throw ArgumentError('Choose up to 64 weekly blocks.');
    }
    if (next.events.length > LockSchedule.maxEvents) {
      throw ArgumentError('Choose up to 128 one-off blocks.');
    }
    if (next.skips.length > LockSchedule.maxSkips) {
      throw ArgumentError('Change up to 128 single dates of weekly blocks.');
    }
    if (!coversLockSchedule(next, lockSchedule, now, location)) {
      requireUnlocked('shorten or turn off Lock hours');
    }
    // Turning them off keeps the weekly times, to restore when turned back on.
    final saved = windows.isNotEmpty
        ? next.schedules
        : next.events.isNotEmpty
        ? const <ScheduleWindow>[]
        : focusHours.isNotEmpty
        ? focusHours
        : focusHoursSaved;
    final value = {
      'schedules': [for (final w in next.schedules) w.toJson()],
      if (windows.isEmpty && (saved.isNotEmpty || next.events.isNotEmpty))
        'saved': [for (final w in saved) w.toJson()],
      if (next.events.isNotEmpty)
        'events': [for (final e in next.events) e.toJson()],
      if (next.skips.isNotEmpty)
        'skips': [for (final s in next.skips) s.toJson()],
    };
    await store.transaction(() async {
      await store.saveSetting('focus_hours', jsonEncode(value['schedules']));
      await store.saveSetting(
        'focus_hours_saved',
        jsonEncode([for (final w in saved) w.toJson()]),
      );
      await store.saveSetting(
        'focus_hours_events',
        jsonEncode(value['events'] ?? const []),
      );
      await store.saveSetting(
        'focus_hours_skips',
        jsonEncode(value['skips'] ?? const []),
      );
      await sharedState.queue('setting', 'focus_hours', value);
    });
    lockSchedule = next;
    focusHoursSaved = List.unmodifiable(saved);
    _changed();
    onSharedChange?.call();
  }

  /// Turns strict mode on or off here and on the account's other devices.
  Future<void> setStrictMode(bool enabled) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    if (!enabled) requireEarnedUnlocked('turn off strict mode');
    await store.transaction(() async {
      await store.saveSetting('strict_mode', '$enabled');
      await sharedState.queue('setting', 'strict_mode', {'enabled': enabled});
    });
    strictMode = enabled;
    _changed();
    onSharedChange?.call();
  }

  Future<void> _loadEarnedTime() async {
    final saved = decodeEarnedTime(await store.setting('earned_time'));
    earnedTimeEnabled = saved.enabled;
    focusPerEarnedMinute = saved.focusMinutes;
    earnedTimeEnabledAt = saved.enabledAt;
    _earnedLeftCache = null;
  }

  /// Turns earned time on or off, or changes how many focused minutes earn
  /// one, here and on the account's other devices. Turning it off or
  /// earning faster loosens blocking, so strict mode may refuse.
  Future<void> setEarnedTime({
    required bool enabled,
    required int focusMinutes,
  }) async {
    if (_resetting) throw StateError('Device reset is in progress.');
    if (focusMinutes < 1 || focusMinutes > maxFocusPerEarnedMinute) {
      throw ArgumentError(
        'Choose 1 to $maxFocusPerEarnedMinute focused minutes.',
      );
    }
    if (earnedTimeEnabled &&
        (!enabled || focusMinutes < focusPerEarnedMinute)) {
      requireEarnedUnlocked(
        enabled ? 'earn time faster' : 'turn off earned time',
      );
    }
    final wasEnabled = earnedTimeEnabled;
    final startedAt = earnedTimeEnabledAt;
    final enabledAt = await store.transaction(() async {
      final enabledAt = !enabled
          ? null
          : wasEnabled
          ? startedAt
          : earnedTimeStart(
              decodeEarnedTimeOff(await store.setting('earned_time_off')),
              now,
              location,
            );
      if (wasEnabled && !enabled) {
        await store.saveSetting(
          'earned_time_off',
          encodeEarnedTimeOff((from: startedAt, until: now)),
        );
      }
      await store.saveSetting(
        'earned_time',
        encodeEarnedTime((
          enabled: enabled,
          focusMinutes: focusMinutes,
          enabledAt: enabledAt,
        )),
      );
      await store.saveSetting('earned_time_pending', 'true');
      return enabledAt;
    });
    earnedTimeEnabled = enabled;
    focusPerEarnedMinute = focusMinutes;
    earnedTimeEnabledAt = enabledAt;
    _earnedLeftCache = null;
    _changed();
    onSharedChange?.call();
    requestForegroundCheck();
    await _updateCompletionAlerts();
  }

  Future<void> setTimezone(String value) async {
    tz.getLocation(value);
    if (value == timezone) return;
    requireEarnedUnlocked('change the timezone');
    await store.transaction(() async {
      await store.saveSetting('timezone', value);
      await sharedState.queue('setting', 'timezone', {'timezone': value});
    });
    timezone = value;
    await reloadUsage();
    onSharedChange?.call();
  }

  Future<void> enableTracking() async {
    if (!tracker.supported) {
      throw StateError('Native tracking requires Windows or Android.');
    }
    if (tracker.isWindows) {
      windowsForegroundEventsActive = await tracker.setWindowsForegroundWatch(
        true,
      );
      if (!windowsForegroundEventsActive) {
        throw StateError(
          'Windows foreground restriction monitoring is unavailable.',
        );
      }
    }
    await store.saveSetting('tracking_enabled', 'true');
    trackingEnabled = true;
    await _setStudyHotkey(true);
    if (tracker.isAndroid) {
      await _adoptAndroidStatus(await tracker.setAndroidTracking(true));
    }
    if (!await tracker.hasAccess()) await tracker.requestAccess();
    await refresh();
  }

  Future<void> disableTracking({
    bool notifyNative = true,
    bool checkUnlock = true,
  }) async {
    // Android stopping on its own is reported with notifyNative false.
    if (notifyNative && checkUnlock) requireEarnedUnlocked('stop tracking');
    if (tracker.isAndroid && notifyNative) {
      await tracker.setAndroidTracking(false);
    }
    await store.saveSetting('tracking_enabled', 'false');
    trackingEnabled = false;
    backgroundTrackingRunning = false;
    trackingError = null;
    if (tracker.isWindows) {
      await tracker.setWindowsForegroundWatch(false);
      windowsForegroundEventsActive = false;
      await _setStudyHotkey(false);
    }
    _openInterval = null;
    _previousObservation = null;
    _webInterval = null;
    _lastWebObservation = null;
    dismissBlock();
    _changed();
  }

  Future<void> _adoptAndroidStatus(AndroidTrackingStatus status) async {
    if (trackingEnabled != status.enabled) {
      await store.saveSetting('tracking_enabled', '${status.enabled}');
    }
    trackingEnabled = status.enabled;
    runtimeCheckedAt = now;
    backgroundTrackingRunning = status.running;
    androidBlockingEnabled = status.blockingEnabled;
    instantBlockingAvailable = status.instantAvailable;
    instantBlockingEnabled = status.instantEnabled;
    trackingError = status.error;
    if (!status.enabled && blockedSource != null) dismissBlock();
  }

  void dismissBlock() {
    if (blockedSource == null && blockMessage == null && !_holdingWindowsBlock) {
      return;
    }
    _holdingWindowsBlock = false;
    if (tracker.isAndroid && blockedSource != null) {
      unawaited(
        tracker.hideAndroidBlock().catchError((Object error) {
          trackingError = 'Could not dismiss Android blocking: $error';
          _changed();
        }),
      );
    }
    blockedSource = null;
    blockMessage = null;
    _changed();
  }

  Future<void> prepareForReset() async {
    if (!accountDeleted) requireEarnedUnlocked('reset this device');
    final hadTimer = _timer != null;
    _resetting = true;
    _timer?.cancel();
    _timer = null;
    _passTimer?.cancel();
    _passTimer = null;
    try {
      await disableTracking(checkUnlock: !accountDeleted);
      await _refreshDone?.future;
      await _updates?.close();
      completionAlertsEnabled = false;
      await store.saveSetting('completion_alerts_enabled', 'false');
      await completionAlerts?.synchronize(enabled: false);
      await browserBridge?.disconnect();
      await browserBridge?.close();
    } catch (_) {
      _resetting = false;
      if (hadTimer && !_disposed) {
        _timer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => unawaited(refresh()),
        );
      }
      _schedulePassEnd();
      rethrow;
    }
  }

  void requestForegroundCheck() {
    if (_disposed || _resetting) return;
    _foregroundCheckPending = true;
    if (!_refreshing) unawaited(refresh());
  }

  Future<void> refresh() async {
    if (_refreshing || _disposed || _resetting) return;
    _foregroundCheckPending = false;
    _refreshing = true;
    _refreshDone = Completer<void>();
    _checkForUpdate();
    try {
      final tick = _ticks++;
      await _endFinishedStudy();
      await _endLongPause();
      if (rules.any((r) => r.countedFrom.values.any(now.isBefore)) &&
          await sharedState.settleMoments()) {
        rules = await store.rules();
        _changed();
      }
      AndroidTrackingStatus? android;
      if (tracker.isAndroid) {
        final title = earnedBalance?.title;
        if (title != _androidEarnedTitle) {
          await tracker.setAndroidEarnedTitle(title);
          _androidEarnedTitle = title;
        }
        android = await tracker.androidStatus();
        await _adoptAndroidStatus(android);
      }
      if (trackingEnabled && tracker.supported) {
        accessGranted = android?.hasUsageAccess ?? await tracker.hasAccess();
        if (!accessGranted) {
          _openInterval = null;
          _previousObservation = null;
          if (blockedSource != null) dismissBlock();
        } else if (tracker.isWindows) {
          var current = tracker.foreground();
          final front = current;
          var inFront = false;
          var idle = false;
          if (current == null) _addressBar = null;
          if (current?.source != _foregroundSource) {
            _foregroundSource = current?.source;
            _foregroundSince = now;
            if (_installedBrowsersAt == null ||
                now.difference(_installedBrowsersAt!) >=
                    _browserRefreshInterval) {
              _installedBrowsers = tracker.installedBrowsers();
              _installedBrowsersAt = now;
            }
          }
          if (current == null && blockedSource != null && !_holdingWindowsBlock) {
            dismissBlock();
          }
          if (blockedSource != null &&
              !_holdingWindowsBlock &&
              restrictionForSource(blockedSource!) == null) {
            dismissBlock();
          }
          if (current != null && current.source == 'windows:grindset.exe') {
            _addressBar = null;
            current = null;
          } else if (current != null) {
            // Without the extension, the site comes from the address bar.
            final browser =
                _isBrowser(current.source) &&
                browserBridge?.observationFor(current.source) == null;
            final activity = await tracker.windowsActivity(
              current.processId,
              browser: browser,
              mediaProcessId: current.mediaProcessId,
            );
            if (!trackingEnabled || _disposed || _resetting) return;
            inFront = activity.current;
            var host = activity.host;
            // While another address is typed, a blocked site is not in front any
            // more: closing it would close the new tab. That only holds while
            // the typing goes on.
            final leaving =
                activity.typing &&
                activity.typingIdle < typingGrace &&
                host != null &&
                restrictionForSource('web:$host') != null;
            if (leaving) host = null;
            _addressBar =
                browser &&
                    activity.current &&
                    (host != null || leaving || activity.newTab)
                ? (source: current.source, host: host)
                : null;
            if (!activity.current) {
              current = null;
            } else if (browser &&
                host != null &&
                restrictWindowsApp != null &&
                await _closeBlockedSite(current, host)) {
              if (!trackingEnabled || _disposed || _resetting) return;
              current = null;
            } else if (current.source != 'windows:grindset.exe' &&
                restrictWindowsApp != null) {
              if (!trackingEnabled || _disposed || _resetting) return;
              final reason = restrictionForSource(current.source);
              if (reason == null) {
                if (!_holdingWindowsBlock) dismissBlock();
              } else {
                blockedSource = current.source;
                blockMessage = reason;
                _changed();
                final presented = await restrictWindowsApp!(current);
                if (!trackingEnabled || _disposed || _resetting) return;
                if (presented) {
                  lastVerifiedWindowsBlockAt = now;
                  lastVerifiedWindowsBlockSource = current.source;
                }
                if (!presented && blockedSource == current.source) {
                  dismissBlock();
                }
                // Enforcement changed foreground. Never account the minimized
                // app as active while its explanation is shown.
                current = null;
              }
            }
            if (current != null &&
                (activity.idleKnown &&
                    activity.mediaAvailable &&
                    activity.idle >= const Duration(minutes: 3) &&
                    !((browserBridge
                                ?.observationFor(current.source)
                                ?.mediaPlaying ??
                            false) ||
                        activity.mediaPlaying))) {
              idle = true;
              current = null;
            }
          }
          if (front != null && inFront && !idle) {
            final site =
                browserBridge?.observationFor(front.source)?.source ??
                _addressBarSite(front.source);
            await _observeStudy([?site, front.source]);
            _checkBlockWarnings([?site, front.source]);
          } else {
            await _observeStudy(null);
          }
          if (!trackingEnabled || _disposed || _resetting) return;
          final observed = now;
          if (current == null || current.source == 'windows:grindset.exe') {
            _openInterval = null;
          } else {
            final previous = _previousObservation;
            final entered = _openInterval?.source != current.source;
            if (entered ||
                previous == null ||
                observed.difference(previous) > const Duration(seconds: 5)) {
              _openInterval = (
                id: _uuid.v4(),
                source: current.source,
                start: observed,
              );
            } else if (observed.isAfter(_openInterval!.start)) {
              await store.putUsage(
                UsageInterval(
                  id: _openInterval!.id,
                  deviceId: deviceId,
                  source: current.source,
                  start: _openInterval!.start,
                  end: observed,
                ),
              );
            }
            if (restrictWindowsApp == null) {
              _checkBlock(current.source, entered: entered);
            }
          }
          await _recordBrowser(current, observed);
          _previousObservation = observed;
        } else {
          if (!backgroundTrackingRunning) {
            if (blockedSource != null) dismissBlock();
            throw StateError(
              android?.error ?? 'Background tracking is stopped. Open Grindset to restart it.',
            );
          }
          final sources = await tracker.androidForegroundSources();
          if (_disposed || _resetting) return;
          if (!androidBlockingEnabled || sources.isEmpty || !trackingEnabled) {
            if (blockedSource != null) dismissBlock();
          } else {
            final restricted = sources
                .where((s) => restrictionForSource(s) != null)
                .firstOrNull;
            if (restricted != null) {
              _checkBlock(restricted);
            } else {
              dismissBlock();
            }
          }
          await _observeStudy(sources.isEmpty ? null : sources);
          if (androidBlockingEnabled && sources.isNotEmpty) {
            _checkBlockWarnings(sources);
          }
          await _showAndroidStudy();
          if (_disposed || _resetting) return;
          if (tick % 15 == 0) {
            final until = now;
            final earliest = until.subtract(const Duration(days: 3));
            var from =
                _lastAndroidImport?.subtract(const Duration(days: 1)) ??
                accountDay(until, location).$1;
            if (from.isBefore(earliest)) from = earliest;
            if (!from.isBefore(until)) from = accountDay(until, location).$1;
            final intervals = await tracker.androidHistory(
              deviceId,
              from,
              until,
            );
            if (_disposed || _resetting) return;
            await store.transaction(() async {
              for (final interval in intervals) {
                await store.putUsage(interval);
              }
              await store.saveSetting(
                'android_imported_until',
                until.toIso8601String(),
              );
            });
            _lastAndroidImport = until;
            await reloadUsage();
          }
        }
      }
      if (_disposed || _resetting) return;
      if (tick % 5 == 0) await _reloadUsage();
      await _checkBudgetWarnings();
      if (tracker.isWindows && trackingEnabled) runtimeCheckedAt = now;
      trackingError = android?.error;
    } catch (error) {
      if (_disposed || _resetting) return;
      trackingError = _interruption(error);
      _webInterval = null;
      _lastWebObservation = null;
      _openInterval = null;
      _previousObservation = null;
      if (tracker.isWindows && blockedSource != null) dismissBlock();
    } finally {
      _refreshing = false;
      _refreshDone?.complete();
      _refreshDone = null;
      if (!_disposed &&
          ((session?.running(now) ?? false) ||
              _uiTickSignature() != _lastUiSignature)) {
        _changed();
      }
      if (_foregroundCheckPending) requestForegroundCheck();
    }
  }

  /// Why tracking stopped working, in words for people where there are any.
  static String _interruption(Object error) => switch (error) {
    TimeoutException() => 'Tracking is interrupted: the system did not answer in time. Grindset keeps trying.',
    StateError(:final message) ||
    PlatformException(:final String message) => message,
    _ => 'Tracking interrupted: $error',
  };

  Future<void> _recordBrowser(ForegroundApp? app, DateTime observed) async {
    final site = app == null ? null : _addressBarSite(app.source);
    final snapshot = app == null
        ? null
        : browserBridge?.observationFor(app.source) ??
              (site != null
                  ? BrowserObservation(
                      source: site,
                      observedAt: observed,
                      mediaPlaying: false,
                    )
                  : null);
    final native = _openInterval;
    if (snapshot == null || native == null) {
      _webInterval = null;
      _lastWebObservation = null;
      return;
    }
    final at = snapshot.observedAt.isAfter(observed)
        ? observed
        : snapshot.observedAt;
    // A new app interval, as after sleep, starts a new site interval too.
    final restarted = _webNativeId != native.id;
    if (_webInterval?.source != snapshot.source || restarted) {
      final previous = _webInterval;
      if (previous != null &&
          !restarted &&
          at.isAfter(previous.start) &&
          _lastWebObservation != null &&
          at.difference(_lastWebObservation!) <= const Duration(seconds: 12)) {
        await store.putUsage(
          UsageInterval(
            id: previous.id,
            deviceId: deviceId,
            source: previous.source,
            start: previous.start,
            end: at,
          ),
        );
      }
      _webInterval = (
        id: _uuid.v4(),
        source: snapshot.source,
        start: at.isAfter(native.start) ? at : native.start,
      );
      _webNativeId = native.id;
      _lastWebObservation = null;
    }
    final open = _webInterval!;
    if (at.isAfter(open.start) &&
        (_lastWebObservation == null || at.isAfter(_lastWebObservation!))) {
      await store.putUsage(
        UsageInterval(
          id: open.id,
          deviceId: deviceId,
          source: open.source,
          start: open.start,
          end: at,
        ),
      );
    }
    _lastWebObservation = at;
  }

  Map<String, Object> websiteRestrictions() {
    final blocked = <Map<String, String>>[];
    // Hundreds of sites share a few rules: decide each rule once.
    final reasons = <ActivityRule, String?>{};
    final spans = <ActivityRule?, (DateTime, DateTime)?>{};
    for (final source
        in rules
            .expand((rule) => rule.sources)
            .expand((source) => [source, ?companionOf(source)])
            .toSet()
            .where((source) => source.startsWith('web:'))) {
      final host = websiteHost(source.substring(4));
      if (host == null) continue;
      final reason = restrictionForSource('web:$host', reasons: reasons);
      if (trackingEnabled && reason != null) {
        final span = _spanFor('web:$host', reason, spans);
        blocked.add({
          'domain': host,
          'reason': reason,
          'name': sourceName('web:$host'),
          // The blocked page draws how far through the block it is.
          if (span != null) 'label': span.label,
          if (span?.from != null) 'from': span!.from!.toIso8601String(),
          if (span != null) 'until': span.until.toIso8601String(),
        });
      }
    }
    return {
      'enabled': trackingEnabled,
      // For the toolbar icon. Not "earned": extensions before 1.6.26 read that
      // as time they could still spend on a site.
      'earnedLeft': ?earnedBalance?.left,
      'blocked': blocked,
      // The blocked page can then ask an AI for a few minutes.
      'askAi': askAi != null,
      // Sites an AI opened, so the toolbar icon can count down.
      'passes': [
        for (final pass in passes.entries)
          if (pass.key.startsWith('web:') && now.isBefore(pass.value))
            {
              'domain': pass.key.substring(4),
              'until': pass.value.toIso8601String(),
            },
      ],
    };
  }

  /// What the browser's toolbar popup shows: the earned minutes, and the
  /// daily limit on [host] with the least time left. Asking is not using.
  Map<String, Object> siteStatus(String? host) {
    final balance = earnedBalance;
    final status = <String, Object>{
      'enabled': trackingEnabled,
      if (balance != null)
        'earned': {'left': balance.left, 'nextIn': balance.nextIn},
    };
    if (host == null || !trackingEnabled) return status;
    final limits = siteLimits(rules, host);
    final today = {
      for (final rule in limits) rule: rule.minutesOn(now, location)!,
    };
    final left = {
      for (final rule in limits)
        rule: Duration(minutes: today[rule]!) - ruleUsage(rule),
    };
    final shown = limits.isEmpty
        ? null
        : (limits..sort((a, b) => left[a]!.compareTo(left[b]!))).first;
    status['site'] = {
      'name': sourceName('web:$host'),
      if (shown != null)
        'limit': {
          'rule': shown.id,
          'name': shown.name,
          'minutes': today[shown]!,
          'left': left[shown]! <= Duration.zero
              ? 0
              : (left[shown]!.inSeconds + 59) ~/ 60,
          if (shown.weekendMinutes != null)
            'days': isWeekend(now, location) ? 'weekends' : 'weekdays',
          'own': limits.length == 1 && limitsOnlySite(shown, host),
        },
    };
    return status;
  }

  /// Sets a daily limit on [host] from the browser: a new rule as the
  /// Activity page makes it when [rule] is null, otherwise a new daily limit
  /// on that rule, which must still be the only one and cover only [host].
  /// A rule with a weekend limit gets the limit that applies today changed;
  /// the other stays.
  Future<Map<String, Object>> limitSite(
    String host,
    int minutes, {
    String? rule,
  }) async {
    if (!trackingEnabled) {
      throw const SiteLimitRefused(
        'Tracking is off in Grindset, so nothing is blocked.',
      );
    }
    final limits = siteLimits(rules, host);
    final old = limits.length == 1 ? limits.single : null;
    if (rule == null ? limits.isNotEmpty : old?.id != rule) {
      throw const SiteLimitRefused('This changed in Grindset. Try again.');
    }
    if (old != null && !limitsOnlySite(old, host)) {
      throw const SiteLimitRefused('Change it in Grindset.');
    }
    try {
      await saveRule(
        old == null
            ? siteLimitRule(_uuid.v4(), host, minutes)
            : _withLimitToday(old, minutes),
        baseRevision: old == null ? 0 : ruleRevision(old.id),
        opened: old,
      );
    } on StrictModeLocked catch (error) {
      throw SiteLimitRefused(error.message);
    } on UnlockPauseNeeded {
      throw const SiteLimitRefused(
        'Change this in Grindset. It asks for a reason first.',
        unlockPause: true,
      );
    }
    return siteStatus(host);
  }

  ActivityRule _withLimitToday(ActivityRule old, int minutes) {
    final weekend = old.weekendMinutes;
    final json = {...old.toJson()}..remove('weekend_minutes');
    if (weekend == null) {
      return ActivityRule.fromJson({...json, 'daily_minutes': minutes});
    }
    final (daily, weekends) = isWeekend(now, location)
        ? (old.dailyMinutes!, minutes)
        : (minutes, weekend);
    return ActivityRule.fromJson({
      ...json,
      'daily_minutes': daily,
      if (weekends != daily) 'weekend_minutes': weekends,
    });
  }

  /// Why [source] is blocked now, or null. [reasons] remembers each rule's
  /// answer across calls made at the same moment.
  String? restrictionForSource(
    String source, {
    Map<ActivityRule, String?>? reasons,
  }) {
    final lock = source.startsWith('windows:')
        ? strictLock ?? earnedLock
        : null;
    if (lock != null && _browserWithoutExtension(source)) {
      return BrowserBridge.supports(source)
          ? 'Strict mode: turn on the Grindset extension in this browser to use it $lock.'
          : 'Strict mode: Grindset can\'t check websites in this browser. Use Chrome, Edge, Firefox or Zen $lock.';
    }
    // Time an AI allowed for this one app or site, even in strict mode.
    if (passUntil(source) != null) return null;
    // A break turns rules off here, but not the earned minutes they need;
    // strict mode never allows one.
    final breaking = onBreak && !strictMode;
    String? reason;
    for (final rule in rules.where(
      (r) =>
          !breaking &&
          r.sources.any((candidate) => matchesSource(candidate, source)),
    )) {
      String? decide() => blockingReason(
        rule: rule,
        now: now,
        location: location,
        intervals: usage,
        focusing: focusing,
        focusHours: inFocusHours,
        study: _studyTime,
      );
      reason = reasons == null
          ? decide()
          : reasons.containsKey(rule)
          ? reasons[rule]
          : reasons[rule] = decide();
      if (reason != null) break;
    }
    // The rule is the ceiling; earned time is a second budget under it.
    if (reason == null && earnedTimeEnabled) {
      final gating = _gatingRules.where(
        (r) => r.sources.any((c) => matchesSource(c, source)),
      );
      if (gating.isNotEmpty && earnedLeft <= 0) return noEarnedTime;
    }
    return reason;
  }

  /// Why a blocking rule's app is shut while the rule itself allows it.
  static const noEarnedTime = 'No earned time left. Focus to earn more.';

  void _checkBlock(String source, {bool entered = false}) {
    final reason = restrictionForSource(source);
    if (reason == null) {
      dismissBlock();
      return;
    }
    final changed = blockedSource != source;
    blockedSource = source;
    blockMessage = reason;
    if ((changed || entered || tracker.isAndroid) && showBlock != null) {
      unawaited(
        showBlock!().catchError((Object error) {
          trackingError = 'Could not show blocking screen: $error';
          _changed();
        }),
      );
    }
  }

  void reportRestrictionFailure(Object error) {
    trackingError = 'Could not restore the desktop restriction window: $error';
    _changed();
  }

  Object _uiTickSignature() {
    final at = now;
    final active = session;
    return (
      running: active?.running(at) ?? false,
      paused: pausedFocus?.id,
      sessionId: active?.id,
      tracking: trackingEnabled,
      access: accessGranted,
      bgRunning: backgroundTrackingRunning,
      androidBlock: androidBlockingEnabled,
      instantAvail: instantBlockingAvailable,
      instantOn: instantBlockingEnabled,
      error: trackingError,
      blocked: blockedSource,
      blockMsg: blockMessage,
      focusHours: inFocusHours,
      onBreak: onBreak,
      study: studySwitch,
      minute: at.millisecondsSinceEpoch ~/ 60000,
      passes: passes.values.where(at.isBefore).length,
      usageCount: usage.length,
      historyCount: history.length,
      browserPaired: browserBridge?.lastPolicyRequestAt != null,
    );
  }

  void _changed() {
    _lastUiSignature = _uiTickSignature();
    // On Windows a tracking problem is a notification, once when it starts,
    // not a notice on every page.
    final error = trackingError;
    if (!_disposed &&
        tracker.isWindows &&
        error != null &&
        _notifiedTrackingError == null) {
      unawaited(
        completionAlerts?.showTrackingProblem(error).catchError((_) {}),
      );
    }
    _notifiedTrackingError = error;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_updates?.close());
    _timer?.cancel();
    _passTimer?.cancel();
    if (tracker.isAndroid) NativeTracker.channel.setMethodCallHandler(null);
    if (tracker.isWindows) {
      tracker.bindWindowsForeground(null);
      tracker.onWindowsStudyHotkey = null;
      unawaited(
        tracker.setWindowsStudyHotkey(false).catchError((Object _) => false),
      );
      unawaited(
        tracker
            .setWindowsForegroundWatch(false)
            .catchError((Object _) => false),
      );
    }
    super.dispose();
  }
}
