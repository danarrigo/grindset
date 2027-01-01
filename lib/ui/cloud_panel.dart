import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, OtpType, PostgrestException, SignOutScope;
import 'package:timezone/timezone.dart' as tz;

import '../app_controller.dart';
import '../core/activity.dart';
import '../data/cloud_sync.dart';
import '../data/shared_state.dart';
import '../platform/app_links.dart';
import 'unlock_pause_dialog.dart';

import 'package:url_launcher/url_launcher.dart';

/// What a saved edit was to, as people know it.
String conflictTitle(SharedChange change) => change.kind == 'setting'
    ? switch (change.id) {
        'timezone' => 'Account timezone',
        'focus_hours' => 'Lock hours',
        'strict_mode' => 'Strict mode',
        _ => 'A setting',
      }
    : change.value?['name'] as String? ?? 'Deleted rule';

/// A shared value in words, to compare a saved edit with the confirmed one.
String conflictDetails(String kind, Map<String, dynamic>? value) {
  if (value == null) return 'Deleted';
  String time(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  String windows(List<ScheduleWindow> list) => list
      .map(
        (s) =>
            '${s.weekdays.map((d) => days[d - 1]).join(', ')} ${time(s.startMinute)}-${time(s.endMinute)}',
      )
      .join('\n');
  if (kind == 'setting' && value['enabled'] is bool) {
    return 'Strict mode: ${value['enabled'] == true ? 'On' : 'Off'}';
  }
  if (kind == 'setting' && value['schedules'] is List) {
    final hours = decodeFocusHours(jsonEncode(value['schedules']));
    final events = decodeLockEvents(jsonEncode(value['events'] ?? const []));
    final skips = decodeScheduleSkips(jsonEncode(value['skips'] ?? const []));
    if (hours.isEmpty && events.isEmpty) return 'Lock hours: Off';
    String dated(DatedTimes times) {
      final day = parseDateKey(times.date)!;
      return '${days[day.weekday - 1]} ${times.date} ${time(times.startMinute)}-${time(times.endMinute)}';
    }

    return [
      'Lock hours:',
      if (hours.isNotEmpty) ...['Every week:', windows(hours)],
      if (events.isNotEmpty) ...['One-off:', ...events.map(dated)],
      if (skips.isNotEmpty) ...['Skipped:', ...skips.map(dated)],
    ].join('\n');
  }
  if (kind == 'setting') return 'Timezone: ${value['timezone']}';
  final rule = ActivityRule.fromJson({...value, 'focus_block': false});
  final schedules = rule.schedules
      .map(
        (s) =>
            '${s.weekdays.map((d) => days[d - 1]).join(', ')} ${time(s.startMinute)}-${time(s.endMinute)}',
      )
      .join('\n');
  return '${rule.name}\nSources: ${rule.sources.join(', ')}\nDaily budget: ${rule.dailyMinutes == null ? 'None' : '${rule.dailyMinutes} min${rule.weekendMinutes == null ? '' : ' (${rule.weekendMinutes} min on weekends)'}'}\nSchedules: ${schedules.isEmpty ? 'None' : schedules}';
}

/// How far ahead this device's clock is, as "This device's clock is about
/// 1 hour fast".
String clockAheadLabel(Duration ahead) {
  final (count, unit) = switch (ahead.inSeconds / 60) {
    final minutes when minutes < 55 => (minutes.round(), 'minute'),
    final minutes when minutes < 47.5 * 60 => ((minutes / 60).round(), 'hour'),
    final minutes => ((minutes / 1440).round(), 'day'),
  };
  return 'This device\'s clock is about $count $unit${count == 1 ? '' : 's'} fast';
}

/// When the last sync was, as "today at 6:32 PM" or "Dec 14 at 6:32 PM".
String lastSyncLabel(
  DateTime at, {
  required DateTime now,
  required tz.Location location,
  required MaterialLocalizations localizations,
  bool alwaysUse24HourFormat = false,
}) {
  final local = tz.TZDateTime.from(at, location);
  final day = accountDay(now, location).$1 == accountDay(at, location).$1
      ? 'today'
      : localizations.formatShortMonthDay(local);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: alwaysUse24HourFormat,
  );
  return 'Last synced $day at $time';
}

const _addressTaken =
    'This address already has an account, so sign in or reset the password.';

/// What went wrong, as one sentence for people. [error] is what was thrown
/// or, as [CloudSync.lastError] keeps it, its text.
String cloudProblem(Object error) {
  final text = '$error';
  if (error is StrictModeLocked || error is UnlockPauseNeeded) return text;
  final own = RegExp(
    r'^(?:Bad state|Invalid argument\(s\)): ([A-Z].*\.)$',
  ).firstMatch(text);
  if (own != null) return own[1]!;

  String? field(String name) =>
      RegExp(', $name: ([\\w-]+)').firstMatch(text)?[1];
  final (code, status, message) = switch (error) {
    AuthException() => (error.code, error.statusCode, error.message),
    PostgrestException() => (error.code, null, ''),
    _ => (field('code'), field('statusCode'), ''),
  };
  if (code == 'invalid_credentials' || message == 'Invalid login credentials') {
    return 'Wrong email or password.';
  }
  if (code == 'email_not_confirmed' || message == 'Email not confirmed') {
    return 'This email is not confirmed yet, so open the link we sent you first.';
  }
  if (code == 'user_already_exists' || code == 'email_exists') {
    return _addressTaken;
  }
  if (status == '429' || code == '429' || (code?.startsWith('over_') ?? false)) {
    return 'Too many tries, so wait a few minutes and try again.';
  }
  if (code == 'weak_password' ||
      (code == 'validation_failed' && message.startsWith('Password'))) {
    return 'The server did not accept this password, so choose a different one.';
  }
  // Without a status, no answer came from the server at all.
  final unanswered =
      text.startsWith('AuthRetryableFetchException') &&
      (status == null || status == 'null');
  if (unanswered ||
      RegExp(
        r'^(Client|\w*Socket|Timeout|Handshake|Tls|Http)\w*( with \w+)?\b',
      ).hasMatch(text) ||
      const {'408', '504', 'request_timeout'}.contains(code) ||
      const {'408', '504'}.contains(status)) {
    return 'Could not reach the server, so check your connection and try again.';
  }
  final short = [code, status]
      .where((c) => c != null && RegExp(r'^(?!null$)[\w-]{1,40}$').hasMatch(c))
      .firstOrNull;
  return short == null
      ? 'Something went wrong, so try again later.'
      : 'Something went wrong, so try again later (code $short).';
}

class CloudPanel extends StatefulWidget {
  const CloudPanel({
    super.key,
    required this.controller,
    this.cloud,
    required this.onChanged,
    this.resetDevice,
  });
  final AppController controller;
  final CloudSync? cloud;
  final VoidCallback onChanged;

  /// Clears this device and closes Grindset; runs after account deletion.
  final Future<void> Function()? resetDevice;
  @override
  State<CloudPanel> createState() => _CloudPanelState();
}

class _CloudPanelState extends State<CloudPanel> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _message;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) setState(() => _message = cloudProblem(error));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onChanged();
      }
    }
  }

  Future<void> _authenticate(bool create) => _run(() async {
    final email = _email.text.trim();
    if (!email.contains('@') || _password.text.isEmpty) {
      throw ArgumentError('Enter an email and password.');
    }
    final auth = widget.cloud!.client.auth;
    if (create) {
      if (_password.text.length < 8) {
        throw ArgumentError('Use at least 8 characters.');
      }
      final created = await auth.signUp(
        email: email,
        password: _password.text,
        emailRedirectTo: AppLinks.confirmation.toString(),
      );
      // Supabase answers this, and sends no email, when the address is taken.
      if (created.user?.identities?.isEmpty ?? false) {
        throw StateError(_addressTaken);
      }
      if (mounted) {
        setState(
          () => _message =
              'Check your email to confirm your account, then sign in.',
        );
      }
    } else {
      await auth.signInWithPassword(email: email, password: _password.text);
    }
    if (mounted) _password.clear();
    final owner = await widget.controller.store.setting('cloud_owner');
    final signedIn = auth.currentUser;
    if (owner != null && signedIn != null && owner != signedIn.id) {
      try {
        await auth
            .signOut(scope: SignOutScope.local)
            .timeout(const Duration(seconds: 20));
      } catch (_) {
        if (auth.currentSession != null) rethrow;
      }
      throw StateError(
        'This device still holds another account\'s data. Export it and use Reset this device below before signing in to a different account. Nothing was uploaded to the new account.',
      );
    }
  });

  Future<void> _resendConfirmation() => _run(() async {
    final email = _email.text.trim();
    if (!email.contains('@')) throw ArgumentError('Enter your email first.');
    await widget.cloud!.client.auth.resend(
      type: OtpType.signup,
      email: email,
      emailRedirectTo: AppLinks.confirmation.toString(),
    );
    if (mounted) {
      setState(
        () => _message = 'Confirmation email requested. Open the newest link, then return here and sign in.',
      );
    }
  });

  Future<void> _review(SharedConflict conflict) async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review offline edit'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Another device changed this item. Confirmed state is currently in use. Applying your saved edit is an explicit replacement, and can conflict again if another edit arrives.',
              ),
              const SizedBox(height: 20),
              Text('Confirmed', style: Theme.of(context).textTheme.titleMedium),
              SelectableText(
                conflictDetails(conflict.change.kind, conflict.confirmedValue),
              ),
              const SizedBox(height: 20),
              Text(
                'Your saved edit',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SelectableText(
                conflictDetails(conflict.change.kind, conflict.change.value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep confirmed'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use saved edit'),
          ),
        ],
      ),
    );
    if (retry == null || !mounted) return;
    if (retry) {
      if (widget.controller.strictLock != null) {
        return _run(
          () async =>
              widget.controller.requireEarnedUnlocked('apply an offline edit'),
        );
      }
      if (widget.controller.needsEarnedUnlockPause) {
        final reason = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (_) => UnlockPauseDialog(
            what: 'apply an offline edit',
            seconds: widget.controller.unlockPause,
            because: widget.controller.unlockPauseBecause,
          ),
        );
        if (reason == null || !mounted) return;
        await _run(
          () => widget.controller.recordUnlock('apply an offline edit', reason),
        );
        if (!mounted || widget.controller.needsEarnedUnlockPause) return;
      }
    }
    await _run(() async {
      if (retry) {
        widget.controller.requireEarnedUnlocked('apply an offline edit');
      }
      final cloud = widget.cloud!;
      await cloud.resolveConflict(
        conflict.change.mutationId,
        retry: retry,
        baseRevision: conflict.confirmedRevision,
      );
      await widget.controller.reloadSharedState();
      if (retry) cloud.requestSync();
    });
  }

  /// Whether strict mode allows [what] now, after the unlock pause if it is on.
  Future<bool> _passLocks(String what) async {
    if ((widget.controller.strictLock ?? widget.controller.earnedLock) !=
        null) {
      await _run(() async => widget.controller.requireEarnedUnlocked(what));
      return false;
    }
    if (widget.controller.needsEarnedUnlockPause) {
      final reason = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UnlockPauseDialog(
          what: what,
          seconds: widget.controller.unlockPause,
          because: widget.controller.unlockPauseBecause,
        ),
      );
      if (reason == null || !mounted) return false;
      await _run(() => widget.controller.recordUnlock(what, reason));
      if (!mounted || widget.controller.needsEarnedUnlockPause) return false;
    }
    return true;
  }

  Future<void> _signOut() async {
    if (!await _passLocks('sign out')) return;
    await _run(() async {
      widget.controller.requireEarnedUnlocked('sign out');
      await widget.cloud!.client.auth.signOut(scope: SignOutScope.local);
    });
  }

  Future<void> _deleteAccount() async {
    if (!await _passLocks('delete your account')) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Delete your account?'),
        content: const Text(
          'This permanently deletes your account and everything synced to it: rules, focus history and usage from every device. It cannot be undone.\n\n'
          'This device is then reset and Grindset closes. Other devices sign out at their next sync but keep what is stored on them until you reset them too.',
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
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      widget.controller.requireEarnedUnlocked('delete your account');
      await widget.cloud!.client.rpc<dynamic>('delete_account');
      widget.controller.accountDeleted = true;
      await widget.resetDevice!();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cloud = widget.cloud;
    final user = cloud?.client.auth.currentUser;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Account & cloud', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (cloud == null) ...[
          const Text(
            'Sync isn\'t available in this build. Everything still works on this device.',
          ),
        ] else if (user == null) ...[
          Text(
            cloud.accountDeleted
                ? 'This account was deleted. What is stored on this device stays until you reset it.'
                : cloud.removed
                ? 'This device was removed from your account on another device. Sign in again to sync it.'
                : 'Sign in on each device to share rules, the focus timer and usage between them.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username],
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(labelText: 'Password'),
            onSubmitted: (_) {
              if (!_busy) _authenticate(false);
            },
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : () => _authenticate(false),
                child: const Text('Sign in'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _authenticate(true),
                child: const Text('Create account'),
              ),
              TextButton(
                onPressed: _busy ? null : _resendConfirmation,
                child: const Text('Resend confirmation email'),
              ),
              TextButton(
                onPressed: () => launchUrl(
                  AppLinks.resetPassword,
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('Forgot password?'),
              ),
            ],
          ),
        ] else ...[
          Text(user.email ?? 'Signed in'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy || cloud.syncing
                    ? null
                    : () => _run(() async {
                        try {
                          await cloud.synchronize(
                            deviceId: widget.controller.deviceId,
                            platform: widget.controller.tracker.isWindows
                                ? 'Windows'
                                : 'Android',
                            since: accountDay(
                              widget.controller.now,
                              widget.controller.location,
                            ).$1,
                          );
                        } finally {
                          await widget.controller.reloadSharedState();
                        }
                        if (mounted) {
                          setState(
                            () => _message =
                                'Account state and usage synchronized.',
                          );
                        }
                      }),
                icon: const Icon(Icons.sync_rounded),
                label: const Text('Sync now'),
              ),
              TextButton(
                onPressed: _busy ? null : _signOut,
                child: const Text('Sign out'),
              ),
              if (widget.resetDevice != null)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: _busy ? null : _deleteAccount,
                  child: const Text('Delete account'),
                ),
            ],
          ),
          if (cloud.lastSync != null)
            Text(
              lastSyncLabel(
                cloud.lastSync!,
                now: widget.controller.now,
                location: widget.controller.location,
                localizations: MaterialLocalizations.of(context),
                alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                  context,
                ),
              ),
              style: const TextStyle(fontSize: 12),
            ),
        ],
        if (user != null && cloud != null) ...[
          if (cloud.clockAhead case final ahead?) ...[
            const SizedBox(height: 16),
            Text(
              '${clockAheadLabel(ahead)}. Turn on automatic time in ${widget.controller.tracker.isWindows ? 'Windows settings' : 'your phone\'s settings'} so new focus sessions can sync.',
            ),
          ],
          if (cloud.notice?.isNotEmpty ?? false) ...[
            const SizedBox(height: 16),
            Text(cloud.notice!),
            TextButton(
              onPressed: _busy ? null : () => _run(cloud.dismissNotice),
              child: const Text('Dismiss'),
            ),
          ],
          if (cloud.conflicts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Saved offline edits (${cloud.conflicts.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final conflict in cloud.conflicts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(conflictTitle(conflict.change)),
                subtitle: const Text(
                  'Confirmed state is in use. Your edit is saved for review.',
                ),
                trailing: TextButton(
                  onPressed: _busy ? null : () => _review(conflict),
                  child: const Text('Review'),
                ),
              ),
          ],
        ],
        if (cloud?.lastError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SelectableText(
              'Sync problem: ${cloudProblem(cloud!.lastError!)} Your data is safe on this device.',
            ),
          ),
        if (_busy || (cloud?.syncing ?? false))
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SelectableText(_message!),
          ),
      ],
    );
  }
}
