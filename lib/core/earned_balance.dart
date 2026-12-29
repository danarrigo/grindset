import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import 'activity.dart';

/// Today's earned minutes, in the words each place that shows them uses.
class EarnedBalance {
  const EarnedBalance({
    required this.left,
    required this.earned,
    required this.nextIn,
  });

  /// Minutes still to use today.
  final int left;

  /// Minutes earned today, used or not.
  final int earned;

  /// Focused minutes until the next one is earned.
  final int nextIn;

  /// The Focus page's line, after its "Earned" heading.
  String get line => left > 0
      ? '$left min left · $earned earned today'
      : '0 min · focus $nextIn more min to earn 1';

  /// The Android tracking notification's title.
  String get title =>
      left > 0 ? '$left min of earned time left' : 'No earned time left';

  /// The Windows tray icon's hover text.
  String get tooltip =>
      'Grindset - ${left > 0 ? '$left min of earned time left' : 'no earned time left'}';
}

/// The account's earned time setting. [enabledAt] is since when it is on; app
/// use before then does not count. Null counts the whole day.
typedef EarnedTime = ({bool enabled, int focusMinutes, DateTime? enabledAt});

const EarnedTime defaultEarnedTime = (
  enabled: true,
  focusMinutes: 5,
  enabledAt: null,
);

/// Reads a saved setting, falling back to the default when missing or
/// invalid.
EarnedTime decodeEarnedTime(String? value) {
  if (value == null) return defaultEarnedTime;
  try {
    final json = jsonDecode(value);
    if (json is Map &&
        json['enabled'] is bool &&
        json['focus_minutes'] is int &&
        (json['focus_minutes'] as int) >= 1 &&
        (json['focus_minutes'] as int) <= 120) {
      final enabledAt = json['enabled_at'];
      return (
        enabled: json['enabled'] as bool,
        focusMinutes: json['focus_minutes'] as int,
        enabledAt: enabledAt is String
            ? DateTime.tryParse(enabledAt)?.toUtc()
            : null,
      );
    }
  } on FormatException {
    // Falls through to the default.
  }
  return defaultEarnedTime;
}

String encodeEarnedTime(EarnedTime value) => jsonEncode({
  'enabled': value.enabled,
  'focus_minutes': value.focusMinutes,
  if (value.enabledAt != null)
    'enabled_at': value.enabledAt!.toUtc().toIso8601String(),
});

/// What turning earned time off remembers: the start it had, null for the
/// whole day, and when it was turned off.
typedef EarnedTimeOff = ({DateTime? from, DateTime until});

/// Reads what was remembered, or null when missing or invalid.
EarnedTimeOff? decodeEarnedTimeOff(String? value) {
  if (value == null) return null;
  try {
    final json = jsonDecode(value) as Map;
    final from = json['from'] as String?;
    return (
      from: from == null ? null : DateTime.parse(from).toUtc(),
      until: DateTime.parse(json['until'] as String).toUtc(),
    );
  } on Object {
    return null;
  }
}

String encodeEarnedTimeOff(EarnedTimeOff value) => jsonEncode({
  'from': value.from?.toUtc().toIso8601String(),
  'until': value.until.toUtc().toIso8601String(),
});

/// The start earned time gets when it is turned on at [now]: the one it had
/// when it was turned [off] on the same account day, or now. A time that a
/// wrong clock put in the future is now.
DateTime? earnedTimeStart(
  EarnedTimeOff? off,
  DateTime now,
  tz.Location location,
) {
  if (off == null || off.until.isBefore(accountDay(now, location).$1)) {
    return now.toUtc();
  }
  final from = off.from;
  return from != null && from.isAfter(now) ? now.toUtc() : from;
}
