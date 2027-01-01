import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import 'punycode.dart';

final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

/// Host identifiers only. URL paths, queries and fragments are never accepted.
String? websiteHost(String value) {
  var host = asciiHost(value.toLowerCase());
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.startsWith('www.') && host.substring(4).contains('.')) {
    host = host.substring(4);
  }
  if (host.isEmpty || host.length > 253) return null;
  return host.split('.').every(_hostLabel.hasMatch) ? host : null;
}

final _androidSource = RegExp(r'^android:[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$');
final _windowsSource = RegExp(r'^windows:[^/\\:\x00-\x1f]+\.exe$');

/// Whether the server accepts [source]: the same rules as its
/// `valid_source` check. Anything else (an installer running as setup.tmp)
/// is kept on this device only.
bool syncableSource(String source) {
  if (source.length > 512) return false;
  if (source.startsWith('android:')) return _androidSource.hasMatch(source);
  if (source.startsWith('windows:')) return _windowsSource.hasMatch(source);
  if (!source.startsWith('web:')) return false;
  final host = source.substring(4);
  if (host.isEmpty || host.length > 253) return false;
  var trimmed = host.toLowerCase();
  while (trimmed.endsWith('.')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  return trimmed.split('.').every(_hostLabel.hasMatch);
}

/// Windows itself and Grindset, which are never blocked. IsProtectedWindowsApp
/// in windows/runner/windows_apps.cpp must list the same.
const protectedWindowsApps = {
  'windows:grindset.exe',
  'windows:explorer.exe',
  'windows:taskmgr.exe',
  'windows:dwm.exe',
  'windows:csrss.exe',
  'windows:winlogon.exe',
  'windows:logonui.exe',
  'windows:lockapp.exe',
  'windows:credentialuibroker.exe',
  'windows:consent.exe',
  'windows:systemsettings.exe',
  'windows:applicationframehost.exe',
  'windows:startmenuexperiencehost.exe',
  'windows:shellexperiencehost.exe',
  'windows:searchhost.exe',
};

/// Whether a rule can block [source].
bool blockableSource(String source) =>
    syncableSource(source) &&
    !protectedWindowsApps.contains(source.toLowerCase());

const _companions = {
  'windows:steam.exe': 'windows:steamwebhelper.exe',
  'windows:xboxpcapp.exe': 'windows:xboxpcappce.exe',
  'windows:riotclientservices.exe': 'windows:riot client.exe',
  'windows:leagueclient.exe': 'windows:leagueclientux.exe',
  'windows:minecraftlauncher.exe': 'windows:minecraft.exe',
  // Minecraft's own Java counts as Minecraft (NativeTracker.windowsExecutable).
  'windows:javaw.exe': 'windows:minecraft.exe',
  'web:copilot.microsoft.com': 'web:copilot.com',
  'web:office.com': 'web:m365.cloud.microsoft',
  'android:com.microsoft.copilot': 'android:com.microsoft.office.officehubrow',
};

/// What a rule for [source] covers besides it: the process that owns the
/// app's window, or the address or app it moved to.
String? companionOf(String source) => _companions[source
        .startsWith('windows:')
    ? source.toLowerCase()
    : source];

/// The app a companion belongs to, otherwise [source] itself.
String primarySource(String source) {
  final lower = source.toLowerCase();
  for (final MapEntry(:key, :value) in _companions.entries) {
    if (value == lower) return key;
  }
  return source;
}

/// Whether [sources] has [source], or the app it is a companion of.
bool namesSource(Set<String> sources, String source) =>
    sources.contains(source) || sources.any((s) => companionOf(s) == source);

const _redirects = {
  'youtu.be': 'youtube.com',
  'redd.it': 'reddit.com',
  'twitter.com': 'x.com',
  'threads.net': 'threads.com',
  'gmail.com': 'mail.google.com',
  'chat.openai.com': 'chatgpt.com',
  'max.com': 'hbomax.com',
  'copilot.microsoft.com': 'copilot.com',
  'office.com': 'm365.cloud.microsoft',
  'microsoft365.com': 'm365.cloud.microsoft',
};

/// The source a pass asked for [source] opens: the site a redirecting address
/// leads to, otherwise [source] itself.
String passTarget(String source) {
  if (!source.startsWith('web:')) return source;
  final target = _redirects[websiteHost(source.substring(4))];
  return target == null ? source : 'web:$target';
}

/// Answers by rule source, then observed source. Both come from small sets
/// (rule and catalog sources, apps and sites seen), so this stays small.
final _matches = <String, Map<String, bool>>{};
var _matchCount = 0;

/// Whether a rule's source covers an observed one. Asked for every rule,
/// source and usage record on each refresh, so answers are remembered.
bool matchesSource(String ruleSource, String observedSource) {
  final known = _matches[ruleSource]?[observedSource];
  if (known != null) return known;
  if (++_matchCount > 100000) {
    _matches.clear();
    _matchCount = 1;
  }
  return (_matches[ruleSource] ??= {})[observedSource] = _matchesSource(
    ruleSource,
    observedSource,
  );
}

bool _matchesSource(String ruleSource, String observedSource) {
  final companion = companionOf(ruleSource);
  return _covers(ruleSource, observedSource) ||
      (companion != null && _covers(companion, observedSource));
}

bool _covers(String ruleSource, String observedSource) {
  if (ruleSource.startsWith('windows:') &&
      observedSource.startsWith('windows:')) {
    return ruleSource.toLowerCase() == observedSource.toLowerCase();
  }
  if (!ruleSource.startsWith('web:') || !observedSource.startsWith('web:')) {
    return ruleSource == observedSource;
  }
  final rule = websiteHost(ruleSource.substring(4));
  final observed = websiteHost(observedSource.substring(4));
  return rule != null &&
      observed != null &&
      (observed == rule || observed.endsWith('.$rule'));
}

class UsageInterval {
  UsageInterval({
    required this.id,
    required this.deviceId,
    required this.source,
    required DateTime start,
    required DateTime end,
  }) : start = start.toUtc(),
       end = end.toUtc() {
    if (!this.end.isAfter(this.start)) {
      throw ArgumentError('A usage interval must have positive duration.');
    }
  }

  final String id;
  final String deviceId;
  final String source;
  final DateTime start;
  // A confirmed observation, never an estimate of an offline device's activity.
  final DateTime end;

  Map<String, Object> toJson() => {
    'id': id,
    'device_id': deviceId,
    'source': source,
    'started_at': start.toIso8601String(),
    'ended_at': end.toIso8601String(),
  };

  factory UsageInterval.fromJson(Map<String, dynamic> json) => UsageInterval(
    id: json['id'] as String,
    deviceId: json['device_id'] as String,
    source: json['source'] as String,
    start: DateTime.parse(json['started_at'] as String),
    end: DateTime.parse(json['ended_at'] as String),
  );
}

/// Time on one device in one app or site that some accounting leaves out.
abstract interface class ExemptTime {
  String get deviceId;
  String get source;
  DateTime get start;
  DateTime get end;
}

/// Time an AI allowed in one app or site, on the device that granted it.
class AiPass implements ExemptTime {
  AiPass({
    required this.id,
    required this.deviceId,
    required this.source,
    required DateTime start,
    required DateTime end,
  }) : start = start.toUtc(),
       end = end.toUtc() {
    if (!this.end.isAfter(this.start)) {
      throw ArgumentError('An AI pass must have positive duration.');
    }
  }

  final String id;
  @override
  final String deviceId;
  @override
  final String source;
  @override
  final DateTime start;
  @override
  final DateTime end;

  Map<String, Object> toJson() => {
    'id': id,
    'device_id': deviceId,
    'source': source,
    'started_at': start.toIso8601String(),
    'ended_at': end.toIso8601String(),
  };

  factory AiPass.fromJson(Map<String, dynamic> json) => AiPass(
    id: json['id'] as String,
    deviceId: json['device_id'] as String,
    source: json['source'] as String,
    start: DateTime.parse(json['started_at'] as String),
    end: DateTime.parse(json['ended_at'] as String),
  );
}

/// Time the user marked as study in one app or site, on the device it was
/// used on. It counts against neither earned minutes nor daily limits.
class StudyPeriod implements ExemptTime {
  StudyPeriod({
    required this.id,
    required this.deviceId,
    required this.source,
    required DateTime start,
    required DateTime end,
  }) : start = start.toUtc(),
       end = end.toUtc() {
    if (!this.end.isAfter(this.start)) {
      throw ArgumentError('A study period must have positive duration.');
    }
  }

  final String id;
  @override
  final String deviceId;
  @override
  final String source;
  @override
  final DateTime start;
  @override
  final DateTime end;

  Map<String, Object> toJson() => {
    'id': id,
    'device_id': deviceId,
    'source': source,
    'started_at': start.toIso8601String(),
    'ended_at': end.toIso8601String(),
  };

  factory StudyPeriod.fromJson(Map<String, dynamic> json) => StudyPeriod(
    id: json['id'] as String,
    deviceId: json['device_id'] as String,
    source: json['source'] as String,
    start: DateTime.parse(json['started_at'] as String),
    end: DateTime.parse(json['ended_at'] as String),
  );
}

/// [intervals] without the time their own device had an AI pass (or a study
/// period) for that app or site. A pass opens nothing on other devices, so
/// their use still shows.
Iterable<UsageInterval> outsidePasses(
  Iterable<UsageInterval> intervals,
  Iterable<ExemptTime> passes,
) sync* {
  final ordered = passes.toList()..sort((a, b) => a.start.compareTo(b.start));
  for (final interval in intervals) {
    UsageInterval part(DateTime from, DateTime until) => UsageInterval(
      id: interval.id,
      deviceId: interval.deviceId,
      source: interval.source,
      start: from,
      end: until,
    );
    var from = interval.start;
    for (final pass in ordered) {
      if (pass.deviceId != interval.deviceId ||
          !pass.end.isAfter(from) ||
          !pass.start.isBefore(interval.end) ||
          !matchesSource(pass.source, interval.source)) {
        continue;
      }
      if (pass.start.isAfter(from)) yield part(from, pass.start);
      from = pass.end;
    }
    if (interval.end.isAfter(from)) yield part(from, interval.end);
  }
}

/// Elapsed usage, not the sum of overlapping device durations.
Duration combinedUsage(
  Iterable<UsageInterval> intervals, {
  DateTime? from,
  DateTime? until,
}) {
  final spans = <(DateTime, DateTime)>[];
  for (final interval in intervals) {
    final start = from != null && interval.start.isBefore(from)
        ? from
        : interval.start;
    final end = until != null && interval.end.isAfter(until)
        ? until
        : interval.end;
    if (end.isAfter(start)) spans.add((start, end));
  }
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  DateTime? start;
  DateTime? end;
  var elapsed = Duration.zero;
  for (final span in spans) {
    if (end == null || span.$1.isAfter(end)) {
      if (start != null && end != null) elapsed += end.difference(start);
      start = span.$1;
      end = span.$2;
    } else if (span.$2.isAfter(end)) {
      end = span.$2;
    }
  }
  if (start != null && end != null) elapsed += end.difference(start);
  return elapsed;
}

(DateTime, DateTime) accountDay(DateTime instant, tz.Location location) {
  final local = tz.TZDateTime.from(instant, location);
  return (
    tz.TZDateTime(location, local.year, local.month, local.day).toUtc(),
    tz.TZDateTime(location, local.year, local.month, local.day + 1).toUtc(),
  );
}

/// Whether the account day [instant] falls on is a Saturday or Sunday.
bool isWeekend(DateTime instant, tz.Location location) =>
    tz.TZDateTime.from(instant, location).weekday >= DateTime.saturday;

class ScheduleWindow {
  ScheduleWindow({
    required Iterable<int> weekdays,
    required this.startMinute,
    required this.endMinute,
  }) : weekdays = Set.unmodifiable(weekdays) {
    if (this.weekdays.isEmpty ||
        this.weekdays.any((d) => d < 1 || d > 7) ||
        startMinute < 0 ||
        startMinute >= 1440 ||
        endMinute < 0 ||
        endMinute >= 1440 ||
        startMinute == endMinute) {
      throw ArgumentError('Choose weekdays and different start/end times.');
    }
  }
  final Set<int> weekdays;
  final int startMinute;
  final int endMinute;

  bool contains(DateTime instant, tz.Location location) {
    final time = tz.TZDateTime.from(instant, location);
    final minute = time.hour * 60 + time.minute;
    if (startMinute < endMinute) {
      return weekdays.contains(time.weekday) &&
          minute >= startMinute &&
          minute < endMinute;
    }
    // After midnight belongs to the weekday on which the window started.
    final previousDay = time.weekday == 1 ? 7 : time.weekday - 1;
    return (minute >= startMinute && weekdays.contains(time.weekday)) ||
        (minute < endMinute && weekdays.contains(previousDay));
  }

  /// When the occurrence of this window that contains [instant] starts and
  /// ends, or null outside it.
  (DateTime, DateTime)? span(DateTime instant, tz.Location location) {
    if (!contains(instant, location)) return null;
    final local = tz.TZDateTime.from(instant, location);
    final minute = local.hour * 60 + local.minute;
    // An overnight window seen after midnight began the day before.
    final day = startMinute > endMinute && minute < endMinute ? -1 : 0;
    final start = tz.TZDateTime(
      location,
      local.year,
      local.month,
      local.day + day,
      0,
      startMinute,
    );
    final end = tz.TZDateTime(
      location,
      local.year,
      local.month,
      local.day + day + (startMinute > endMinute ? 1 : 0),
      0,
      endMinute,
    );
    return (start.toUtc(), end.toUtc());
  }

  Map<String, Object> toJson() => {
    'weekdays': weekdays.toList(),
    'start_minute': startMinute,
    'end_minute': endMinute,
  };
  factory ScheduleWindow.fromJson(Map<String, dynamic> json) => ScheduleWindow(
    weekdays: (json['weekdays'] as List).cast<int>(),
    startMinute: json['start_minute'] as int,
    endMinute: json['end_minute'] as int,
  );
}

final _calendarDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The calendar date of [day], as in "2027-01-05".
String dateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// The calendar date [key] names, as UTC midnight, or null when there is none.
DateTime? parseDateKey(String key) {
  if (!_calendarDate.hasMatch(key)) return null;
  final day = DateTime.parse('${key}T00:00:00Z');
  return day.year > 0 && dateKey(day) == key ? day : null;
}

DateTime _localDate(DateTime instant, tz.Location location) {
  final local = tz.TZDateTime.from(instant, location);
  return DateTime.utc(local.year, local.month, local.day);
}

/// Times on one date of the account's timezone. An end before the start is on
/// the next day.
sealed class DatedTimes {
  DatedTimes({
    required this.date,
    required this.startMinute,
    required this.endMinute,
  }) {
    if (parseDateKey(date) == null ||
        startMinute < 0 ||
        startMinute >= 1440 ||
        endMinute < 0 ||
        endMinute >= 1440 ||
        startMinute == endMinute) {
      throw ArgumentError('Choose a date and different start/end times.');
    }
  }

  /// As in "2027-01-05".
  final String date;
  final int startMinute;
  final int endMinute;

  Map<String, Object> toJson() => {
    'date': date,
    'start_minute': startMinute,
    'end_minute': endMinute,
  };
}

/// A Lock block on one date only.
class LockEvent extends DatedTimes {
  LockEvent({
    required super.date,
    required super.startMinute,
    required super.endMinute,
  });
  factory LockEvent.fromJson(Map<String, dynamic> json) => LockEvent(
    date: json['date'] as String,
    startMinute: json['start_minute'] as int,
    endMinute: json['end_minute'] as int,
  );
}

/// A date on which the weekly block with these times does not start.
class ScheduleSkip extends DatedTimes {
  ScheduleSkip({
    required super.date,
    required super.startMinute,
    required super.endMinute,
  });
  factory ScheduleSkip.fromJson(Map<String, dynamic> json) => ScheduleSkip(
    date: json['date'] as String,
    startMinute: json['start_minute'] as int,
    endMinute: json['end_minute'] as int,
  );
}

/// One block of a [LockSchedule] on the date it starts: of a weekly [window],
/// or of a one-off [event].
class LockOccurrence {
  const LockOccurrence._(this.day, {this.window, this.event});

  /// UTC midnight of the date it starts on.
  final DateTime day;
  final ScheduleWindow? window;
  final LockEvent? event;

  int get startMinute => window?.startMinute ?? event!.startMinute;
  int get endMinute => window?.endMinute ?? event!.endMinute;
  bool get overnight => startMinute > endMinute;

  /// Minutes from midnight of [day] to the end.
  int get untilMinute => endMinute + (overnight ? 1440 : 0);

  (DateTime, DateTime) span(tz.Location location) => (
    tz.TZDateTime(
      location,
      day.year,
      day.month,
      day.day,
      0,
      startMinute,
    ).toUtc(),
    tz.TZDateTime(
      location,
      day.year,
      day.month,
      day.day + (overnight ? 1 : 0),
      0,
      endMinute,
    ).toUtc(),
  );
}

/// All Lock hours: weekly blocks without the skipped dates, and one-off
/// blocks. Older versions know only [schedules].
class LockSchedule {
  LockSchedule({
    Iterable<ScheduleWindow> schedules = const [],
    Iterable<LockEvent> events = const [],
    Iterable<ScheduleSkip> skips = const [],
  }) : schedules = List.unmodifiable(schedules),
       events = List.unmodifiable(events),
       skips = List.unmodifiable(skips);

  static const maxSchedules = 64;
  static const maxEvents = 128;
  static const maxSkips = 128;

  final List<ScheduleWindow> schedules;
  final List<LockEvent> events;
  final List<ScheduleSkip> skips;

  bool get isEmpty => schedules.isEmpty && events.isEmpty;

  /// Whether anything is locked at [now] or later.
  bool isOn(DateTime now, tz.Location location) =>
      schedules.isNotEmpty ||
      events.any(
        (event) => LockOccurrence._(
          parseDateKey(event.date)!,
          event: event,
        ).span(location).$2.isAfter(now),
      );

  /// The blocks that start on the date of [day].
  List<LockOccurrence> startingOn(DateTime day) {
    final date = DateTime.utc(day.year, day.month, day.day);
    final key = dateKey(date);
    return [
      for (final window in schedules)
        if (window.weekdays.contains(date.weekday) &&
            !skips.any((s) => s.date == key && _sameTimes(s, window)))
          LockOccurrence._(date, window: window),
      for (final event in events)
        if (event.date == key) LockOccurrence._(date, event: event),
    ];
  }

  static bool _sameTimes(ScheduleSkip skip, ScheduleWindow window) =>
      skip.startMinute == window.startMinute &&
      skip.endMinute == window.endMinute;

  List<LockOccurrence> _at(DateTime instant, tz.Location location) {
    final time = tz.TZDateTime.from(instant, location);
    final minute = time.hour * 60 + time.minute;
    final today = _localDate(instant, location);
    return [
      // After midnight belongs to the date on which the block started.
      for (final block in startingOn(today.subtract(const Duration(days: 1))))
        if (minute + 1440 < block.untilMinute) block,
      for (final block in startingOn(today))
        if (minute >= block.startMinute && minute < block.untilMinute) block,
    ];
  }

  bool contains(DateTime instant, tz.Location location) =>
      !isEmpty && _at(instant, location).isNotEmpty;

  /// When the locked time around [instant] starts and ends, across blocks that
  /// overlap or touch, or null outside them. It looks at most 8 days each way,
  /// for a schedule that never opens.
  (DateTime, DateTime)? span(DateTime instant, tz.Location location) {
    if (isEmpty) return null;
    final active = _at(instant, location);
    if (active.isEmpty) return null;
    var (start, end) = active.first.span(location);
    final today = _localDate(instant, location);
    final nearby = [
      for (final block in active.skip(1)) block.span(location),
      for (var day = -8; day <= 8; day++)
        for (final block in startingOn(today.add(Duration(days: day))))
          block.span(location),
    ];
    var grew = true;
    while (grew) {
      grew = false;
      for (final (from, until) in nearby) {
        if (from.isAfter(end) || until.isBefore(start)) continue;
        if (from.isBefore(start)) {
          start = from;
          grew = true;
        }
        if (until.isAfter(end)) {
          end = until;
          grew = true;
        }
      }
    }
    return (start, end);
  }

  /// Minute of the day the next block starts today, or null if none does.
  int? nextStartToday(DateTime now, tz.Location location) {
    final local = tz.TZDateTime.from(now, location);
    final minute = local.hour * 60 + local.minute;
    int? next;
    for (final block in startingOn(_localDate(now, location))) {
      final start = block.startMinute;
      if (start > minute && (next == null || start < next)) next = start;
    }
    return next;
  }

  /// Without one-off blocks and skipped dates more than 2 days old.
  LockSchedule pruneExpired(DateTime now, tz.Location location) {
    final oldest = dateKey(
      _localDate(now, location).subtract(const Duration(days: 2)),
    );
    bool recent(DatedTimes times) => times.date.compareTo(oldest) >= 0;
    return LockSchedule(
      schedules: schedules,
      events: events.where(recent),
      skips: skips.where(recent),
    );
  }

  /// With [next] in place of [block] on its date, or without it.
  LockSchedule changeOnce(LockOccurrence block, [LockEvent? next]) =>
      LockSchedule(
        schedules: schedules,
        events: [
          for (final event in events)
            if (!identical(event, block.event)) event,
          ?next,
        ],
        skips: [
          ...skips,
          if (block.window case final window?)
            ScheduleSkip(
              date: dateKey(block.day),
              startMinute: window.startMinute,
              endMinute: window.endMinute,
            ),
        ],
      );

  /// With [next] in place of the weekly block [old], or without it. Dates that
  /// were skipped stay skipped.
  LockSchedule changeWeekly(ScheduleWindow old, [ScheduleWindow? next]) {
    final kept = [
      for (final window in schedules)
        if (!identical(window, old)) window,
    ];
    bool skipOf(ScheduleSkip skip, ScheduleWindow window) =>
        _sameTimes(skip, window) &&
        window.weekdays.contains(parseDateKey(skip.date)!.weekday);
    return LockSchedule(
      schedules: [
        for (final window in schedules)
          if (!identical(window, old)) window else ?next,
      ],
      events: events,
      skips: [
        for (final skip in skips) ...[
          if (!skipOf(skip, old) || kept.any((w) => skipOf(skip, w))) skip,
          if (next != null &&
              skipOf(skip, old) &&
              next.weekdays.contains(parseDateKey(skip.date)!.weekday))
            ScheduleSkip(
              date: skip.date,
              startMinute: next.startMinute,
              endMinute: next.endMinute,
            ),
        ],
      ],
    );
  }

  LockSchedule withWindow(ScheduleWindow window) => LockSchedule(
    schedules: [...schedules, window],
    events: events,
    skips: skips,
  );

  LockSchedule withEvent(LockEvent event) => LockSchedule(
    schedules: schedules,
    events: [...events, event],
    skips: skips,
  );

  /// The locked minutes of the date [day], as merged ranges.
  List<(int, int)> _lockedOn(DateTime day) => _merged([
    for (final block in startingOn(day.subtract(const Duration(days: 1))))
      if (block.untilMinute > 1440) (0, block.untilMinute - 1440),
    for (final block in startingOn(day))
      (block.startMinute, block.untilMinute.clamp(0, 1440)),
  ]);
}

/// Whether [next] still locks every minute from [now] on that [old] did.
bool coversLockSchedule(
  LockSchedule next,
  LockSchedule old,
  DateTime now,
  tz.Location location,
) {
  // Weeks without one-off blocks or skipped dates follow the weekly blocks.
  if (!coversWindows(next.schedules, old.schedules)) return false;
  final today = _localDate(now, location);
  final days = {
    for (var day = 0; day <= 7; day++) today.add(Duration(days: day)),
    for (final times in <DatedTimes>[...old.events, ...old.skips, ...next.skips])
      // An overnight block also locks the next day.
      for (var day = 0; day <= 1; day++)
        parseDateKey(times.date)!.add(Duration(days: day)),
  };
  final local = tz.TZDateTime.from(now, location);
  final tonight = tz.TZDateTime(
    location,
    today.year,
    today.month,
    today.day,
    23,
    59,
  );
  // When clocks go back later today, some of its minutes come again.
  final repeated = (local.timeZoneOffset - tonight.timeZoneOffset).inMinutes;
  final minute = local.hour * 60 + local.minute - (repeated > 0 ? repeated : 0);
  for (final day in days) {
    if (day.isBefore(today)) continue;
    final from = day == today ? minute : 0;
    final covered = next._lockedOn(day);
    for (final (start, end) in old._lockedOn(day)) {
      if (end <= from) continue;
      final needed = start < from ? from : start;
      if (!covered.any((have) => have.$1 <= needed && have.$2 >= end)) {
        return false;
      }
    }
  }
  return true;
}

class ActivityRule {
  ActivityRule({
    required this.id,
    required this.name,
    required Iterable<String> sources,
    this.focusBlock = true,
    this.dailyMinutes,
    this.weekendMinutes,
    Iterable<ScheduleWindow> schedules = const [],
    this.earnedBlock,
    Map<String, DateTime> countedFrom = const {},
  }) : sources = Set.unmodifiable(sources),
       schedules = List.unmodifiable(schedules),
       countedFrom = Map.unmodifiable(countedFrom) {
    if (name.trim().isEmpty ||
        this.sources.isEmpty ||
        (dailyMinutes != null && dailyMinutes! <= 0) ||
        (weekendMinutes != null &&
            (dailyMinutes == null || weekendMinutes! <= 0))) {
      throw ArgumentError(
        'An activity needs a name, sources, and positive limit.',
      );
    }
  }
  final String id;
  final String name;
  final Set<String> sources;
  final bool focusBlock;
  final int? dailyMinutes;

  /// The limit on Saturday and Sunday in place of [dailyMinutes], if any.
  final int? weekendMinutes;
  final List<ScheduleWindow> schedules;
  final bool? earnedBlock;

  /// When each of [sources] was added, or started to need earned minutes. Use
  /// before then does not count against them. One without a moment counts the
  /// whole day.
  final Map<String, DateTime> countedFrom;

  /// Whether anything blocks it on this device, rather than only tracking it.
  bool get blocks =>
      focusBlock || dailyMinutes != null || schedules.isNotEmpty;

  bool get gatesEarnedTime => earnedBlock ?? blocks;

  /// The daily limit of the account day [instant] falls on: [weekendMinutes]
  /// on Saturday and Sunday when set, otherwise [dailyMinutes].
  int? minutesOn(DateTime instant, tz.Location location) =>
      isWeekend(instant, location)
      ? weekendMinutes ?? dailyMinutes
      : dailyMinutes;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sources': sources.toList(),
    'focus_block': focusBlock,
    'daily_minutes': dailyMinutes,
    if (weekendMinutes != null) 'weekend_minutes': weekendMinutes,
    'schedules': schedules.map((s) => s.toJson()).toList(),
    if (earnedBlock != null) 'earned_block': earnedBlock,
    if (countedFrom.isNotEmpty)
      'counted_from': {
        for (final source in sources)
          if (countedFrom[source] case final from?)
            source: from.toUtc().toIso8601String(),
      },
  };
  factory ActivityRule.fromJson(Map<String, dynamic> json) => ActivityRule(
    id: json['id'] as String,
    name: json['name'] as String,
    sources: (json['sources'] as List).cast<String>(),
    focusBlock: json['focus_block'] as bool,
    dailyMinutes: json['daily_minutes'] as int?,
    weekendMinutes: json['weekend_minutes'] as int?,
    schedules: (json['schedules'] as List).map(
      (s) => ScheduleWindow.fromJson(Map<String, dynamic>.from(s as Map)),
    ),
    earnedBlock: json['earned_block'] as bool?,
    countedFrom: {
      for (final MapEntry(:key, :value)
          in (json['counted_from'] as Map? ?? const {}).entries)
        key as String: DateTime.parse(value as String).toUtc(),
    },
  );
  String encode() => jsonEncode(toJson());
}

/// The records [rule] covers. A day has thousands of records but few apps
/// and sites, so each source is checked against the rule once.
Iterable<UsageInterval> usageOf(
  ActivityRule rule,
  Iterable<UsageInterval> intervals,
) {
  final covered = <String, bool>{};
  return intervals.where(
    (i) => covered[i.source] ??= rule.sources.any(
      (source) => matchesSource(source, i.source),
    ),
  );
}

final _wholeDay = DateTime.utc(0);

/// When use of [source] starts to count against earned minutes: the earliest
/// moment among the [rules] that need them and cover it, [_wholeDay] when one
/// has none, or null when none covers it. What had [stopped] counts as well.
DateTime? _countedFrom(
  Iterable<ActivityRule> rules,
  String source, [
  StoppedCounting stopped = const {},
]) {
  DateTime? earliest;
  for (final rule in rules) {
    if (!rule.gatesEarnedTime) continue;
    for (final own in rule.sources) {
      if (!matchesSource(own, source)) continue;
      final from = rule.countedFrom[own] ?? _wholeDay;
      if (earliest == null || from.isBefore(earliest)) earliest = from;
    }
  }
  for (final MapEntry(:key, :value) in stopped.entries) {
    if (!matchesSource(key, source)) continue;
    final from = value.from ?? _wholeDay;
    if (earliest == null || from.isBefore(earliest)) earliest = from;
  }
  return earliest;
}

/// The part of [intervals] that counts against earned minutes under [rules].
Iterable<UsageInterval> countedUsage(
  Iterable<ActivityRule> rules,
  Iterable<UsageInterval> intervals,
) sync* {
  final starts = <String, DateTime?>{};
  for (final interval in intervals) {
    final from = starts.putIfAbsent(
      interval.source,
      () => _countedFrom(rules, interval.source),
    );
    if (from == null || !interval.end.isAfter(from)) continue;
    yield interval.start.isBefore(from)
        ? UsageInterval(
            id: interval.id,
            deviceId: interval.deviceId,
            source: interval.source,
            start: from,
            end: interval.end,
          )
        : interval;
  }
}

/// What stopped needing earned minutes, by source: since when it had counted,
/// null for the whole day, and when it stopped.
typedef StoppedCounting = Map<String, ({DateTime? from, DateTime until})>;

/// What of [stopped] still matters at [now]: what stopped on the same account
/// day. A time that a wrong clock put in the future is now.
StoppedCounting stoppedToday(
  StoppedCounting stopped,
  DateTime now,
  tz.Location location,
) {
  DateTime past(DateTime time) => time.isAfter(now) ? now : time;
  final today = accountDay(now, location).$1;
  return {
    for (final MapEntry(:key, :value) in stopped.entries)
      if (!value.until.isBefore(today))
        key: (
          from: value.from == null ? null : past(value.from!),
          until: past(value.until),
        ),
  };
}

/// [stopped] once [next] replaces the rules [previous] at [now]: with what
/// needed earned minutes and no rule covers any more.
StoppedCounting stoppedAfter(
  StoppedCounting stopped,
  List<ActivityRule> previous,
  List<ActivityRule> next,
  DateTime now,
) {
  final after = {...stopped};
  for (final rule in previous.where((r) => r.gatesEarnedTime)) {
    for (final source in rule.sources) {
      if (_countedFrom(next, source) != null) continue;
      final from = _countedFrom(previous, source, stopped)!;
      after[source] = (from: from == _wholeDay ? null : from, until: now);
    }
  }
  return after;
}

/// The [ActivityRule.countedFrom] of [rule] when it replaces [previous] at
/// [now]. What [previous] already counted keeps its moment, and what one of
/// the [others] counts, or had [stopped] today, takes it over.
Map<String, DateTime> countedFromAfter(
  ActivityRule rule,
  ActivityRule? previous,
  DateTime now, {
  Iterable<ActivityRule> others = const [],
  StoppedCounting stopped = const {},
}) {
  if (!rule.gatesEarnedTime) return const {};
  final counted = previous != null && previous.gatesEarnedTime
      ? previous
      : null;
  final moments = <String, DateTime>{};
  for (final source in rule.sources) {
    if (counted != null && counted.sources.contains(source)) {
      if (counted.countedFrom[source] case final from?) moments[source] = from;
      continue;
    }
    final from = _countedFrom([?counted, ...others], source, stopped);
    if (from == _wholeDay) continue;
    moments[source] = from == null || from.isAfter(now) ? now : from;
  }
  return moments;
}

/// [moments] without those too old to fall on today in any timezone.
Map<String, DateTime> recentMoments(
  Map<String, DateTime> moments,
  DateTime now,
) {
  final oldest = now.subtract(const Duration(days: 2));
  return {
    for (final MapEntry(:key, :value) in moments.entries)
      if (value.isAfter(oldest)) key: value,
  };
}

ActivityRule withCountedFrom(
  ActivityRule rule,
  Map<String, DateTime> moments,
) => ActivityRule.fromJson({
  ...rule.toJson(),
  'counted_from': {
    for (final MapEntry(:key, :value) in moments.entries)
      key: value.toIso8601String(),
  },
});

/// Call for each rule matching the foreground source. No rule lifts another.
/// Time in [study] periods does not count toward the daily limit.
String? blockingReason({
  required ActivityRule rule,
  required DateTime now,
  required tz.Location location,
  required Iterable<UsageInterval> intervals,
  bool focusing = false,
  bool focusHours = false,
  Iterable<StudyPeriod> study = const [],
}) {
  if (rule.schedules.any((s) => s.contains(now, location))) {
    return 'Scheduled restriction';
  }
  if (rule.minutesOn(now, location) case final minutes?) {
    final (start, end) = accountDay(now, location);
    final covered = usageOf(rule, intervals);
    final used = combinedUsage(
      study.isEmpty ? covered : outsidePasses(covered, study),
      from: start,
      until: now.isBefore(end) ? now : end,
    );
    if (used >= Duration(minutes: minutes)) {
      return 'Daily budget reached';
    }
  }
  if (focusing && rule.focusBlock) return 'Focus session in progress';
  if (focusHours && rule.focusBlock) return 'Lock hours';
  return null;
}

/// Focus hours as stored: a JSON list of schedule windows.
List<ScheduleWindow> decodeFocusHours(String json) => List.unmodifiable([
  for (final window in jsonDecode(json) as List)
    ScheduleWindow.fromJson(Map<String, dynamic>.from(window as Map)),
]);

/// One-off Lock blocks as stored: a JSON list.
List<LockEvent> decodeLockEvents(String json) => List.unmodifiable([
  for (final event in jsonDecode(json) as List)
    LockEvent.fromJson(Map<String, dynamic>.from(event as Map)),
]);

/// Skipped dates of weekly Lock blocks as stored: a JSON list.
List<ScheduleSkip> decodeScheduleSkips(String json) => List.unmodifiable([
  for (final skip in jsonDecode(json) as List)
    ScheduleSkip.fromJson(Map<String, dynamic>.from(skip as Map)),
]);

/// Whether [next] blocks at least everything [old] does: no app removed, no
/// higher limit on weekdays or on weekends, focus blocking and every
/// scheduled time kept.
bool isStricter(ActivityRule old, ActivityRule next) =>
    old.sources.every(next.sources.contains) &&
    (!old.focusBlock || next.focusBlock) &&
    (!old.gatesEarnedTime || next.gatesEarnedTime) &&
    _noHigher(old.dailyMinutes, next.dailyMinutes) &&
    _noHigher(
      old.weekendMinutes ?? old.dailyMinutes,
      next.weekendMinutes ?? next.dailyMinutes,
    ) &&
    coversWindows(next.schedules, old.schedules);

bool _noHigher(int? old, int? next) =>
    old == null || (next != null && next <= old);

List<(int, int)> _weeklySegments(Iterable<ScheduleWindow> windows) {
  final raw = <(int, int)>[];
  for (final w in windows) {
    for (final day in w.weekdays) {
      final offset = (day - 1) * 1440;
      if (w.startMinute < w.endMinute) {
        raw.add((offset + w.startMinute, offset + w.endMinute));
      } else {
        raw.add((offset + w.startMinute, offset + 1440));
        final nextOffset = (day % 7) * 1440;
        if (w.endMinute > 0) raw.add((nextOffset, nextOffset + w.endMinute));
      }
    }
  }
  return _merged(raw);
}

/// [ranges] in order, with those that overlap or touch as one.
List<(int, int)> _merged(List<(int, int)> ranges) {
  if (ranges.isEmpty) return const [];
  final raw = [...ranges]..sort(
    (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
  );
  final merged = <(int, int)>[raw.first];
  for (final seg in raw.skip(1)) {
    final last = merged.last;
    if (seg.$1 <= last.$2) {
      if (seg.$2 > last.$2) merged[merged.length - 1] = (last.$1, seg.$2);
    } else {
      merged.add(seg);
    }
  }
  return merged;
}

/// Whether [next] still blocks every time [old] did.
bool coversWindows(
  Iterable<ScheduleWindow> next,
  Iterable<ScheduleWindow> old,
) {
  final required = _weeklySegments(old);
  if (required.isEmpty) return true;
  final covered = _weeklySegments(next);
  return required.every(
    (need) => covered.any((have) => have.$1 <= need.$1 && have.$2 >= need.$2),
  );
}
