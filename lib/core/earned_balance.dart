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

  /// Under the "Earned time" heading in the Windows sidebar.
  String get short => '$left min left';

  /// The Android tracking notification's title.
  String get title =>
      left > 0 ? '$left min of earned time left' : 'No earned time left';

  /// The Windows tray icon's hover text.
  String get tooltip =>
      'Grindset - ${left > 0 ? '$left min of earned time left' : 'no earned time left'}';
}
