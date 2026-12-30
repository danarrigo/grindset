import 'activity.dart';

enum SessionPhase { focus, rest }

class FocusSession {
  FocusSession({
    required this.id,
    required this.phase,
    required DateTime start,
    required DateTime end,
    this.label = 'Deep work',
  }) : start = start.toUtc(),
       end = end.toUtc() {
    if (!this.end.isAfter(this.start)) {
      throw ArgumentError('Invalid session duration');
    }
  }
  final String id;
  final SessionPhase phase;
  final DateTime start;
  final DateTime end;
  final String label;

  Duration remaining(DateTime now) =>
      now.isBefore(end) ? end.difference(now) : Duration.zero;
  bool running(DateTime now) => !now.isBefore(start) && now.isBefore(end);
  bool focusing(DateTime now) => phase == SessionPhase.focus && running(now);

  /// A session resumed after a pause is saved in parts; they all share the
  /// first part's id, before any '+'.
  String get rootId => id.split('+').first;

  FocusSession finish(DateTime now) => FocusSession(
    id: id,
    phase: phase,
    start: start,
    label: label,
    end: now.isBefore(end) && now.isAfter(start) ? now : end,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'phase': phase.name,
    'started_at': start.toIso8601String(),
    'ended_at': end.toIso8601String(),
    'label': label,
  };
  factory FocusSession.fromJson(Map<String, dynamic> json) => FocusSession(
    id: json['id'] as String,
    phase: SessionPhase.values.byName(json['phase'] as String),
    start: DateTime.parse(json['started_at'] as String),
    end: DateTime.parse(json['ended_at'] as String),
    label: json['label'] as String,
  );
}

/// A focus session paused on this device: what is left of it to resume.
class PausedFocus {
  PausedFocus({
    required this.id,
    required this.label,
    required this.left,
  }) {
    if (left <= Duration.zero || left > const Duration(days: 1)) {
      throw ArgumentError('Paused focus time must be positive.');
    }
  }

  /// The [FocusSession.rootId] of the parts saved so far.
  final String id;
  final String label;
  final Duration left;

  Map<String, Object> toJson() => {
    'id': id,
    'label': label,
    'left_ms': left.inMilliseconds,
  };
  factory PausedFocus.fromJson(Map<String, dynamic> json) => PausedFocus(
    id: json['id'] as String,
    label: json['label'] as String,
    left: Duration(milliseconds: json['left_ms'] as int),
  );
}

/// Whether a session that took [total], its parts before a pause included,
/// ran to its end. Lengths are whole minutes, which one ended early misses.
/// Each pause can drop part of a millisecond.
bool ranFullLength(Duration total) {
  const lost = Duration(milliseconds: 10);
  final full = total + lost;
  return full >= const Duration(minutes: 1) &&
      full.inMicroseconds % Duration.microsecondsPerMinute <=
          lost.inMicroseconds;
}

/// Time focused between [from] and [until] in [sessions]: focus phases only,
/// overlapping time once, a running session up to [until].
Duration focusedBetween(
  Iterable<FocusSession> sessions,
  DateTime from,
  DateTime until,
) => combinedUsage(
  [
    for (final s in sessions)
      if (s.phase == SessionPhase.focus &&
          s.start.isBefore(until) &&
          s.end.isAfter(from))
        UsageInterval(
          id: s.id,
          deviceId: '',
          source: 'focus',
          start: s.start,
          end: s.end,
        ),
  ],
  from: from,
  until: until,
);
