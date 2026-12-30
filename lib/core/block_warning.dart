import 'package:timezone/timezone.dart' as tz;

import 'activity.dart';

enum BlockCause {
  earned,
  newDay,
  pass,
  dailyLimit,
  lockHours,
  schedule,
  breakEnd,
}

class UpcomingBlock {
  const UpcomingBlock({required this.cause, required this.at, this.ruleId});
  final BlockCause cause;
  final DateTime at;

  /// The rule whose daily limit or set times block, for those causes.
  final String? ruleId;

  /// Whole minutes left, rounded up, at least 1.
  int minutesLeft(DateTime now) {
    final minutes =
        at.difference(now).inMicroseconds / Duration.microsecondsPerMinute;
    return minutes <= 1 ? 1 : minutes.ceil();
  }

  String title(String name, DateTime now) =>
      '$name closes in ${minutesLeft(now)} min';

  String body(tz.Location location) {
    final time = clockTime(at, location);
    return switch (cause) {
      BlockCause.earned => 'Your earned time is almost gone.',
      BlockCause.newDay => 'Earned time starts over at midnight.',
      BlockCause.pass => 'The time the AI gave is almost up.',
      BlockCause.dailyLimit => 'Its daily limit is almost reached.',
      BlockCause.lockHours => 'Lock hours start at $time.',
      BlockCause.schedule => 'Its blocked time starts at $time.',
      BlockCause.breakEnd => 'Your break ends at $time.',
    };
  }
}

/// As in "9:00 AM", in [location].
String clockTime(DateTime at, tz.Location location) {
  final local = tz.TZDateTime.from(at, location);
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  return '$hour:${local.minute.toString().padLeft(2, '0')} '
      '${local.hour < 12 ? 'AM' : 'PM'}';
}

/// When an app or site that is open now gets blocked within [horizon] if it
/// stays in use, and why; null when it does not. It mirrors blocking: the
/// earliest cause wins.
///
/// [rules] are the rules that cover the app. [used] gives a rule's time
/// toward its daily limit so far. [earnedLeft] is the earned time left, or
/// null when earned time does not gate the app. [passUntil] is when an AI
/// pass for it ends; [breakUntil] when a 15-minute break ends (null in
/// strict mode); [focusUntil] when a focus session that would shut it ends.
/// While [studying] it, its earned minutes and daily limits stand still.
UpcomingBlock? upcomingBlock({
  required DateTime now,
  required tz.Location location,
  required Iterable<ActivityRule> rules,
  required Duration Function(ActivityRule rule) used,
  List<ScheduleWindow> lockHours = const [],
  Duration? earnedLeft,
  DateTime? passUntil,
  DateTime? breakUntil,
  DateTime? focusUntil,
  bool studying = false,
  Duration horizon = const Duration(minutes: 2),
}) {
  final limit = now.add(horizon);
  final (_, midnight) = accountDay(now, location);
  final covering = rules.toList();
  final pass = passUntil != null && passUntil.isAfter(now) ? passUntil : null;
  final rest = breakUntil != null && breakUntil.isAfter(now)
      ? breakUntil
      : null;

  // Daily-limit time grows while the app is used, except while studying.
  Duration usedAt(ActivityRule rule, DateTime at) {
    if (studying) return used(rule);
    final (start, _) = accountDay(at, location);
    final (today, _) = accountDay(now, location);
    if (start != today) return at.difference(start);
    return used(rule) + at.difference(now);
  }

  bool rulesBlockAt(DateTime at) {
    if (rest != null && rest.isAfter(at)) return false;
    if (focusUntil != null && focusUntil.isAfter(at)) return true;
    final locked = lockHours.any((w) => w.contains(at, location));
    for (final rule in covering) {
      if (rule.schedules.any((s) => s.contains(at, location))) return true;
      final minutes = rule.minutesOn(at, location);
      if (minutes != null && usedAt(rule, at) >= Duration(minutes: minutes)) {
        return true;
      }
      if (rule.focusBlock && locked) return true;
    }
    return false;
  }

  if (pass != null) {
    if (pass.isAfter(limit)) return null;
    // A pass leaves earned minutes alone, so they are as they are now, but
    // none are left once a new day starts.
    final earnedGone =
        earnedLeft != null &&
        (earnedLeft <= Duration.zero || !pass.isBefore(midnight));
    return earnedGone || rulesBlockAt(pass)
        ? UpcomingBlock(cause: BlockCause.pass, at: pass)
        : null;
  }

  final found = <UpcomingBlock>[];
  if (earnedLeft != null) {
    found.add(UpcomingBlock(cause: BlockCause.newDay, at: midnight));
    if (!studying) {
      found.add(
        UpcomingBlock(cause: BlockCause.earned, at: now.add(earnedLeft)),
      );
    }
  }
  if (rest != null && !rest.isAfter(limit) && rulesBlockAt(rest)) {
    found.add(UpcomingBlock(cause: BlockCause.breakEnd, at: rest));
  }
  bool afterBreak(DateTime at) => rest == null || at.isAfter(rest);
  if (!studying) {
    // The count starts again at midnight, so only today's limit can be met.
    for (final rule in covering) {
      final minutes = rule.minutesOn(now, location);
      if (minutes == null) continue;
      final at = now.add(Duration(minutes: minutes) - used(rule));
      if (at.isBefore(midnight) && afterBreak(at)) {
        found.add(
          UpcomingBlock(cause: BlockCause.dailyLimit, at: at, ruleId: rule.id),
        );
      }
    }
  }
  // Lock hours and set times start on a whole minute.
  final local = tz.TZDateTime.from(now, location);
  var minute = tz.TZDateTime(
    location,
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute + 1,
  ).toUtc();
  while (!minute.isAfter(limit)) {
    if (afterBreak(minute)) {
      for (final rule in covering) {
        if (rule.schedules.any((s) => s.contains(minute, location))) {
          found.add(
            UpcomingBlock(
              cause: BlockCause.schedule,
              at: minute,
              ruleId: rule.id,
            ),
          );
        }
      }
      if (covering.any((r) => r.focusBlock) &&
          lockHours.any((w) => w.contains(minute, location))) {
        found.add(UpcomingBlock(cause: BlockCause.lockHours, at: minute));
      }
    }
    minute = minute.add(const Duration(minutes: 1));
  }
  UpcomingBlock? first;
  for (final block in found) {
    if (block.at.isAfter(limit) || !block.at.isAfter(now)) continue;
    if (first == null || block.at.isBefore(first.at)) first = block;
  }
  return first;
}
