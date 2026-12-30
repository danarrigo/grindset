import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/focus_session.dart';
import '../core/budget_warning.dart';

/// Shared notification identity for the replaceable timer alarm and optional
/// immediate budget warnings. Budget warnings never modify the timer alarm.
class CompletionAlerts {
  CompletionAlerts({required this.android, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final bool android;
  final DateTime Function() _clock;
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _id = 4302;
  Future<void>? _initialization;
  Future<void> _tail = Future.value();
  int _generation = 0;

  Future<void> _initialize() => _initialization ??=
      () async {
        final ready = await _plugin.initialize(
          onDidReceiveNotificationResponse: _pressed,
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_notification'),
            windows: WindowsInitializationSettings(
              appName: 'Grindset',
              appUserModelId: 'app.grindset',
              guid: 'e92ecb75-223b-4d5b-9f98-75b0f301c656',
            ),
          ),
        );
        if (ready != true) {
          throw StateError('The OS notification service is unavailable.');
        }
      }().catchError((Object error, StackTrace trace) {
        _initialization = null;
        Error.throwWithStackTrace(error, trace);
      });

  static const _updateId = 4307;
  static const _updatePayload = 'update:';
  static const _downloadAction = 'update_download';
  void Function(String version, {required bool download})? _onUpdate;

  static const _timerPayload = 'timer';
  static const _breakAction = 'timer_break';
  static const _focusAction = 'timer_focus';
  void Function(SessionPhase? start)? _onTimer;

  static const _usage = MethodChannel('app.grindset/usage');
  Future<void> _launchTail = Future.value();
  int _presses = 0;

  /// Hears taps on the update notification: [handler] gets its version, and
  /// whether Download update was pressed. Includes the tap that started the
  /// app, which only Android reports this way.
  Future<void> bindUpdateActions(
    void Function(String version, {required bool download}) handler,
  ) async {
    _onUpdate = handler;
    await _respondToLaunch();
  }

  /// Hears presses on the timer's notice: [handler] gets the timer a button
  /// asked for, or null when the notice itself was pressed. Includes the
  /// press that started the app, which only Android reports this way.
  Future<void> bindTimerActions(
    void Function(SessionPhase? start) handler,
  ) async {
    _onTimer = handler;
    await _respondToLaunch();
  }

  /// Android opened a screen on the running app, maybe from a notice.
  Future<void> activityCreated() => _respondToLaunch();

  /// Android remembers the press that opened a screen. Once acted on, Android
  /// forgets it, so no later check acts on it again.
  Future<void> _respondToLaunch() {
    final check = _launchTail.then((_) async {
      await _initialize();
      if (!android) return;
      final presses = _presses;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final response = launch?.notificationResponse;
      // A press heard meanwhile is the same one, already acted on.
      if (presses != _presses ||
          launch?.didNotificationLaunchApp != true ||
          response == null) {
        return;
      }
      final payload = response.payload ?? '';
      if (!_isBound(payload)) return;
      await _usage.invokeMethod<void>('launchHandled');
      _respond(response);
    });
    _launchTail = check.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return check;
  }

  bool _isBound(String payload) => payload.startsWith(_timerPayload)
      ? _onTimer != null
      : payload.startsWith(_updatePayload) && _onUpdate != null;

  void _pressed(NotificationResponse response) {
    if (android) {
      if (!_isBound(response.payload ?? '')) return;
      _presses++;
      unawaited(
        _usage.invokeMethod<void>('launchHandled').catchError((Object _) {}),
      );
    }
    _respond(response);
  }

  void _respond(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null) return;
    // Windows gives a button's arguments as the payload.
    if (payload.startsWith(_timerPayload)) {
      final action = response.actionId ?? payload;
      _onTimer?.call(switch (action) {
        _breakAction => SessionPhase.rest,
        _focusAction => SessionPhase.focus,
        _ => null,
      });
      return;
    }
    if (!payload.startsWith(_updatePayload)) return;
    _onUpdate?.call(
      payload.substring(_updatePayload.length),
      download: response.actionId == _downloadAction,
    );
  }

  /// A newer release exists. Returns false when notifications are blocked.
  Future<bool> showUpdate(String version, Uri download) async {
    await _initialize();
    if (android &&
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()!
                .areNotificationsEnabled() !=
            true) {
      return false;
    }
    await _plugin.show(
      id: _updateId,
      title: 'Grindset $version is available',
      body: 'Download it, then install it over this version to keep your data.',
      payload: '$_updatePayload$version',
      notificationDetails: NotificationDetails(
        android: const AndroidNotificationDetails(
          'grindset_update',
          'App updates',
          channelDescription: 'When a newer version of Grindset is out.',
          actions: [
            AndroidNotificationAction(
              _downloadAction,
              'Download update',
              showsUserInterface: true,
            ),
          ],
        ),
        windows: WindowsNotificationDetails(
          actions: [
            // Windows opens the browser itself, even after Grindset quit.
            WindowsAction(
              content: 'Download update',
              arguments: '$download',
              activationType: WindowsActivationType.protocol,
            ),
          ],
        ),
      ),
    );
    return true;
  }

  /// Android: whether notifications, or alarms on time, are not allowed.
  Future<bool> permissionMissing() async {
    await _initialize();
    if (!android) return false;
    final implementation = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()!;
    return await implementation.areNotificationsEnabled() != true ||
        await implementation.canScheduleExactNotifications() != true;
  }

  Future<void> requestPermission({bool exactAlarm = true}) async {
    await _initialize();
    if (!android) return;
    final implementation = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()!;
    if (await implementation.requestNotificationsPermission() != true) return;
    if (exactAlarm &&
        await implementation.canScheduleExactNotifications() != true) {
      await implementation.requestExactAlarmsPermission();
    }
  }

  Future<String?> showBudgetWarnings(
    List<BudgetWarning> warnings, {
    bool Function()? enabled,
  }) async {
    if (warnings.isEmpty) return null;
    await _initialize();
    if (enabled?.call() == false) return null;
    if (android &&
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()!
                .areNotificationsEnabled() !=
            true) {
      return 'System notifications are blocked. Budget warnings remain visible in Grindset.';
    }
    if (enabled?.call() == false) return null;
    await _plugin.show(
      id: 4303,
      title: 'Daily budget running low',
      body: warnings.length == 1
          ? warnings.single.message
          : '${warnings.length} activities have used at least 80% of their daily budgets. Open Grindset Rules for remaining time.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'grindset_budget',
          'Budget warnings',
          channelDescription:
              'Optional warnings before a daily activity limit.',
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(),
      ),
    );
    return null;
  }

  /// The app or site in front is about to be blocked. Returns false when
  /// Android blocks notifications.
  Future<bool> showBlockWarning(String title, String body) async {
    await _initialize();
    if (android &&
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()!
                .areNotificationsEnabled() !=
            true) {
      return false;
    }
    await _plugin.show(
      id: 4309,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'grindset_block_warning',
          'Before an app is blocked',
          channelDescription: "A notice 2 minutes before the app or site you're using gets blocked.",
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(),
      ),
    );
    return true;
  }

  /// An AI gave [minutes] in [name], until [until]. Android counts down to
  /// it and clears the notification then; Windows says how long.
  Future<void> showPass(String name, int minutes, DateTime until) async {
    await _initialize();
    final left = until.difference(_clock());
    if (left <= Duration.zero) return;
    await _plugin.show(
      id: 4306,
      title: '$name is open',
      body: 'For $minutes min. Then it is blocked again.',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'grindset_pass',
          'Time from AI',
          channelDescription: 'How long an app the AI opened stays open before it is blocked again.',
          importance: Importance.low,
          priority: Priority.low,
          onlyAlertOnce: true,
          showWhen: true,
          when: until.millisecondsSinceEpoch,
          usesChronometer: true,
          chronometerCountDown: true,
          timeoutAfter: left.inMilliseconds,
        ),
        windows: const WindowsNotificationDetails(),
      ),
    );
  }

  /// Windows: tracking stopped working, so rules may not apply.
  Future<void> showTrackingProblem(String error) async {
    await _initialize();
    await _plugin.show(
      id: 4305,
      title: 'Grindset tracking stopped',
      body: '$error Rules may not block until it works again.',
      notificationDetails: const NotificationDetails(
        windows: WindowsNotificationDetails(),
      ),
    );
  }

  /// What the study switch's shortcut did on Windows, or its one-time tip.
  /// Returns false when Android blocks notifications.
  Future<bool> showStudy(String title, String body) async {
    await _initialize();
    if (android &&
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()!
                .areNotificationsEnabled() !=
            true) {
      return false;
    }
    await _plugin.show(
      id: 4308,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'grindset_study',
          'Study switch',
          channelDescription: 'A one-time tip on turning on the study switch.',
        ),
        windows: WindowsNotificationDetails(),
      ),
    );
    return true;
  }

  /// Windows, without the browser extension: a blocked site's tab was closed.
  Future<void> showSiteClosed(String host, String reason) async {
    await _initialize();
    await _plugin.show(
      id: 4304,
      title: '$host is blocked',
      body:
          '$reason${reason.endsWith('.') ? '' : '.'} Grindset closed the tab.',
      notificationDetails: const NotificationDetails(
        windows: WindowsNotificationDetails(),
      ),
    );
  }

  /// How long a focus session stays paused before a reminder.
  static const pauseReminder = Duration(minutes: 10);

  /// Schedules the alert for [session]'s end or, when it is [paused], a
  /// reminder [pauseReminder] after the pause began. A focus session's alert
  /// says [focused], and offers a break when [offerBreak].
  Future<String?> synchronize({
    required bool enabled,
    FocusSession? session,
    bool paused = false,
    String? focused,
    bool offerBreak = true,
  }) {
    final generation = ++_generation;
    final operation = _tail.then((_) async {
      if (generation != _generation) return null;
      await _initialize();
      // Both platforms cancel pending schedules, including unpackaged Windows.
      // Windows requires MSIX identity only for removing already-delivered toasts.
      await _plugin.cancel(id: _id);
      if (!enabled || session == null) return null;
      final due = paused ? session.end.add(pauseReminder) : session.end;
      if (!due.isAfter(_clock().toUtc())) return null;
      var exact = true;
      if (android) {
        final implementation = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()!;
        if (await implementation.areNotificationsEnabled() != true) {
          return 'Completion notifications are blocked in Android Settings.';
        }
        exact = await implementation.canScheduleExactNotifications() == true;
      }
      // A permission dialog or OS call may have outlived the requested deadline.
      // A shared session's start can be slightly ahead of this device's clock.
      // Its confirmed end still needs an alarm; only expired ends are skipped.
      if (generation != _generation || !due.isAfter(_clock().toUtc())) {
        return null;
      }
      // The SDK serializes whole seconds. Round up so an alarm cannot claim
      // completion before the timer's real, sub-second deadline.
      final alarmEnd = DateTime.fromMillisecondsSinceEpoch(
        ((due.microsecondsSinceEpoch + 999999) ~/ 1000000) * 1000,
        isUtc: true,
      );
      final focus = session.phase == SessionPhase.focus;
      final actions = paused
          ? const <(String, String)>[]
          : focus
          ? [
              if (offerBreak) (_breakAction, 'Start break'),
              (_focusAction, 'Focus again'),
            ]
          : const [(_focusAction, 'Lock in')];
      await _plugin.zonedSchedule(
        id: _id,
        title: paused
            ? 'Focus is still paused'
            : focus
            ? 'Focus done'
            : 'Break over',
        body: paused
            ? 'Your apps stay shut. Open Grindset to resume or end the session.'
            : focus
            ? focused
            : 'Ready to focus again?',
        payload: _timerPayload,
        scheduledDate: tz.TZDateTime.from(alarmEnd, tz.UTC),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'grindset_completion',
            'Session completion',
            channelDescription: 'An alert when your manually started focus or break timer finishes.',
            importance: Importance.high,
            priority: Priority.high,
            actions: [
              for (final (id, title) in actions)
                AndroidNotificationAction(id, title, showsUserInterface: true),
            ],
          ),
          windows: WindowsNotificationDetails(
            actions: [
              for (final (id, title) in actions)
                WindowsAction(content: title, arguments: id),
            ],
          ),
        ),
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return exact
          ? null
          : 'Exact alarm permission is off. Completion alerts may be delayed by Android.';
    });
    // Keep subsequent cancellation usable after a platform error. Callers still
    // receive that error on their own operation and can show it truthfully.
    _tail = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }
}
