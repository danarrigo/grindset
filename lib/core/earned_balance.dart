import 'dart:convert';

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

/// The account's earned time setting.
typedef EarnedTime = ({bool enabled, int focusMinutes});

const EarnedTime defaultEarnedTime = (enabled: true, focusMinutes: 5);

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
      return (
        enabled: json['enabled'] as bool,
        focusMinutes: json['focus_minutes'] as int,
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
});
