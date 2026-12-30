import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../core/activity.dart';
import '../core/punycode.dart';
import '../core/rule_presets.dart';
import '../core/service_catalog.dart';
import '../platform/windows_apps.dart';
import 'appearance.dart';
import 'error_text.dart';
import 'schedule_editor.dart';
import 'schedule_summary.dart';
import 'source_label.dart';

class RuleEditor extends StatefulWidget {
  const RuleEditor({
    super.key,
    required this.sources,
    this.known = const {},
    this.rule,
    this.preset,
    this.timezone = 'account timezone',
    this.loadWindowsApps,
    this.browseWindowsApp,
    this.iconFor,
    this.labelFor,
    this.loadInstalledApps,
    this.recentUse = const [],
    this.earnedTime = true,
  }) : assert(rule == null || preset == null);

  /// Apps and websites this device has used.
  final Set<String> sources;

  /// Those of other devices and rules: only found by searching.
  final Set<String> known;

  /// Whether blocking rules' apps also need minutes earned by focusing.
  final bool earnedTime;
  final ActivityRule? rule;
  final RulePreset? preset;
  final String timezone;
  final Future<List<WindowsApp>> Function()? loadWindowsApps;
  final Future<WindowsApp?> Function()? browseWindowsApp;

  /// Installed app icon among [sources], when the platform can provide one.
  final Widget Function(List<String> sources, String name, double size)?
  iconFor;

  /// The installed app's own name for a source, when known.
  final String? Function(String source)? labelFor;

  /// Every app on this phone, as source to name, so none needs typing.
  final Future<Map<String, String>> Function()? loadInstalledApps;

  /// Time per source over the last week, most first, for "You use these most".
  final List<({String source, Duration duration})> recentUse;
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

const _limitChoices = [15, 30, 60];
const _weekendChoices = [30, 60, 120];

class _RuleEditorState extends State<RuleEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _minutes;
  late final TextEditingController _weekendMinutes;
  final _search = TextEditingController();
  late final Set<String> _selected;
  late bool _focus;
  late bool _budget;
  late bool _customLimit;
  late bool _weekend;
  late bool _customWeekend;
  late bool _scheduled;

  /// Whether when it blocks was changed here. All devices share whether a rule
  /// needs earned time, so a focus choice that a focus profile made, or that
  /// came with the rule, does not decide it.
  bool _blockingEdited = false;
  late bool _picking;
  late final List<ScheduleDraft> _schedules;
  final _windowsApps = <String, WindowsApp>{};
  final _installed = <String, String>{};
  bool _loadingApps = false;
  String? _appsError;
  final _openFamilies = <String>{};
  String? _error;
  String _sourceQuery = '';

  /// Once the name is typed, picking apps no longer renames the rule.
  late bool _nameEdited = widget.rule != null || widget.preset != null;

  /// What was tapped, in order, for naming the rule after it.
  final _picks = <String, Set<String>>{};

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final preset = widget.preset;
    _name = TextEditingController(text: rule?.name ?? preset?.name);
    final minutes = rule?.dailyMinutes ?? preset?.dailyMinutes ?? 30;
    _minutes = TextEditingController(text: '$minutes');
    _customLimit = !_limitChoices.contains(minutes);
    _weekend = rule?.weekendMinutes != null;
    final weekend = rule?.weekendMinutes ?? 120;
    _weekendMinutes = TextEditingController(text: '$weekend');
    _customWeekend = !_weekendChoices.contains(weekend);
    _selected = {...?rule?.sources, ...?preset?.sources};
    _picking = _selected.isEmpty;
    _focus = rule?.focusBlock ?? true;
    _budget = rule?.dailyMinutes != null || preset != null;
    _scheduled = rule?.schedules.isNotEmpty ?? false;
    _schedules = [
      for (final window in rule?.schedules ?? <ScheduleWindow>[])
        ScheduleDraft(window),
    ];
    if (_schedules.isEmpty) _schedules.add(ScheduleDraft());
    widget.loadInstalledApps?.call().then((apps) {
      if (mounted) setState(() => _installed.addAll(apps));
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _name.dispose();
    _minutes.dispose();
    _weekendMinutes.dispose();
    _search.dispose();
    super.dispose();
  }

  /// The Windows app in [typed]: a name ending in .exe, also with its folder
  /// or in quotes. Null for a web address, which may end in .exe too.
  static String? _windowsApp(String typed) {
    final path = typed
        .replaceAll(RegExp(r'^["\u201c]|["\u201d]$'), '')
        .trim()
        .toLowerCase();
    // A drive or a backslash before any slash makes it a path.
    final folder = RegExp(
      r'^(?:[a-z]:[\\/](?:.*[\\/])?|[^/]*\\(?:.*[\\/])?)',
    ).firstMatch(path);
    final name = path.substring(folder?.end ?? 0);
    return RegExp(r'^[^/\\:*?"<>|\x00-\x1f]+\.exe$').hasMatch(name)
        ? 'windows:$name'
        : null;
  }

  /// Lines, and commas outside quotes. A comma in a link belongs to it, as in
  /// google.com/maps/@-6.2,106.8, unless a space or a new address follows.
  static final _separator = RegExp(
    r'\n|,(?=(?:[^"]*"[^"]*")*[^"]*$)'
    r'(?:(?=\s|$|(?:https?|web|android|windows|[a-z]):)'
    r'|(?<!\w[/?#][^\s,]\S*,))',
    caseSensitive: false,
  );

  /// An ending such as .com, or an IP address.
  static final _address = RegExp(r'\.[a-z][a-z0-9-]*$|^(?:\d+\.){3}\d+$');

  static Iterable<String> _entries(String text) =>
      text.split(_separator).map((s) => s.trim()).where((s) => s.isNotEmpty);

  /// Normalizes typed websites ("YouTube.com", "https://x.com"), Windows apps
  /// ("game.exe") and app IDs.
  Set<String> _parseTyped(String text) => _entries(text)
      .map((raw) {
        if (_windowsApp(raw) case final app?) return app;
        // Keyboard capitalization must not change the platform prefix. Keep
        // the identifier itself intact, particularly case-sensitive packages.
        final source = raw.replaceFirstMapped(
          RegExp(r'^(windows|android|web):', caseSensitive: false),
          (match) => match[0]!.toLowerCase(),
        );
        if (source.startsWith('windows:')) {
          final id = source.toLowerCase();
          if (!RegExp(r'^windows:[^/\\:\x00-\x1f]+\.exe$').hasMatch(id)) {
            throw ArgumentError(
              'Use a Windows app such as windows:chrome.exe.',
            );
          }
          return id;
        }
        if (source.startsWith('android:')) {
          if (!syncableSource(source)) {
            throw ArgumentError(
              'Use an Android app ID such as android:com.google.android.youtube.',
            );
          }
          return source;
        }
        final address = source.startsWith('web:')
            ? source.substring(4)
            : source;
        final link = address.indexOf('://');
        final scheme = link < 0 ? null : address.substring(0, link);
        if (scheme != null &&
            !const {'http', 'https'}.contains(scheme.toLowerCase())) {
          throw ArgumentError('Type a website such as example.com.');
        }
        var candidate = (scheme == null ? address : address.substring(link + 3))
            .split(RegExp(r'[/?#]'))
            .first;
        if (scheme != null) {
          candidate = candidate.substring(candidate.lastIndexOf('@') + 1);
        }
        final port = candidate.indexOf(':');
        if (port >= 0) candidate = candidate.substring(0, port);
        final host = websiteHost(candidate);
        if (host == null || !_address.hasMatch(host)) {
          throw ArgumentError('Type a website such as example.com.');
        }
        return 'web:$host';
      })
      .toSet();

  /// Websites or app IDs typed into search, when it reads as those. Plain
  /// words ("goo") are searches, not websites.
  Set<String>? _typed(String query) {
    final entries = _entries(query);
    if (entries.isEmpty ||
        entries.any(
          (s) =>
              _windowsApp(s) == null &&
              (s.contains(' ') || !s.contains(RegExp('[.:]'))),
        )) {
      return null;
    }
    try {
      return _parseTyped(query);
    } on ArgumentError {
      return null;
    }
  }

  void _toggle(_Choice choice, bool add) => setState(() {
    if (add) {
      _selected.addAll(choice.sources);
      _picks[choice.name] = choice.sources;
    } else {
      // Only what this choice covers: unticking Gmail keeps google.com.
      _selected.removeWhere(
        (selected) => choice.sources.any((s) => matchesSource(s, selected)),
      );
    }
    if (!_nameEdited) _name.text = _autoName();
  });

  /// "YouTube", "YouTube and TikTok", "YouTube, TikTok and 2 more", after
  /// the choices tapped that still have something selected.
  String _autoName() {
    _picks.removeWhere((_, sources) => !sources.any(_selected.contains));
    final names = _picks.keys.toList();
    return switch (names.length) {
      0 => '',
      1 => names.single,
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]}, ${names[1]} and ${names.length - 2} more',
    };
  }

  bool? get _earnedBlock => _blockingEdited ? null : widget.rule?.earnedBlock;

  void _save() {
    if (!_form.currentState!.validate()) return;
    try {
      final sources = {..._selected};
      if (sources.isEmpty) {
        throw ArgumentError('Choose at least one app or website.');
      }
      if (sources.length > 256) {
        throw ArgumentError('Choose up to 256 apps and websites.');
      }
      if (sources.any((s) => !syncableSource(s))) {
        throw ArgumentError(
          'Use valid website domains, Android app IDs or Windows .exe names.',
        );
      }
      final daily = _budget ? int.parse(_minutes.text) : null;
      final weekend = _budget && _weekend
          ? int.parse(_weekendMinutes.text)
          : null;
      final rule = ActivityRule(
        id: widget.rule?.id ?? const Uuid().v4(),
        name: _name.text.trim(),
        sources: sources,
        focusBlock: _focus,
        dailyMinutes: daily,
        weekendMinutes: weekend == daily ? null : weekend,
        schedules: _scheduled
            ? _schedules.map((draft) => draft.save()).toList()
            : [],
        earnedBlock: _earnedBlock,
      );
      Navigator.pop(context, rule);
    } catch (error) {
      setState(() => _error = errorText(error));
    }
  }

  String _appName(String source) =>
      serviceFor(source)?.name ??
      _windowsApps[source.toLowerCase()]?.name ??
      _installed[source] ??
      widget.labelFor?.call(source) ??
      sourceName(source);

  /// Where a choice works: "Web, Android, Windows".
  String _platforms(Iterable<String> sources) => [
    if (sources.any((s) => s.startsWith('web:'))) 'Web',
    if (sources.any((s) => s.startsWith('android:'))) 'Android',
    if (sources.any((s) => s.startsWith('windows:'))) 'Windows',
  ].join(', ');

  _Choice _serviceChoice(
    CatalogService service, [
    Iterable<String> extra = const [],
  ]) {
    final sources = {...service.sources, ...extra};
    return _Choice(
      service.name,
      sources,
      '${service.category} · ${_platforms(sources)}',
    );
  }

  _Choice _familyChoice(CatalogFamily family) {
    // "Search, Gmail, YouTube and 9 more" fits one line on a phone.
    final names = family.members
        .take(3)
        .map((m) => m.replaceFirst('${family.name} ', ''))
        .join(', ');
    return _Choice(
      family.name,
      family.sources,
      '$names and ${family.members.length - 3} more',
      family: family,
    );
  }

  /// Apps this device has used or found.
  List<_Choice> _deviceApps() =>
      _choices([...widget.sources, ..._windowsApps.keys, ..._installed.keys]);

  /// [sources] by name. A known service brings all of its apps and websites,
  /// so picking Instagram here covers Instagram everywhere.
  List<_Choice> _choices(Iterable<String> sources) {
    final observed = sources
        .map((s) => s.startsWith('windows:') ? s.toLowerCase() : s)
        .where(blockableSource)
        .toSet();
    return [
      for (final MapEntry(:key, :value) in _group(observed).entries)
        if (serviceNamed(key) case final service?)
          _serviceChoice(service, value)
        else
          _Choice(
            key,
            value.toSet(),
            [
              if (value.any((s) => _windowsApps[s]?.running == true)) 'Running',
              _platforms(value),
            ].join(' · '),
          ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The apps and sites with the most time this week, grouped the way the
  /// picker shows them. Whole browsers are left out: blocking one blocks
  /// every site, which the sites themselves cover better.
  List<_Choice> _mostUsed() {
    final totals = <String, (Duration, Set<String>)>{};
    for (final (:source, :duration) in widget.recentUse) {
      if (duration < const Duration(minutes: 1) ||
          !blockableSource(source) ||
          serviceFor(source)?.category == 'Whole browser') {
        continue;
      }
      final name = _appName(source);
      final (time, sources) = totals[name] ?? (Duration.zero, <String>{});
      totals[name] = (time + duration, {...sources, source});
    }
    final top = totals.entries.toList()
      ..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    return [
      for (final MapEntry(key: name, value: (time, sources)) in top.take(5))
        if (serviceNamed(name) case final service?)
          _Choice(service.name, {
            ...service.sources,
            ...sources,
          }, '${durationLabel(time)} this week')
        else
          _Choice(name, sources, '${durationLabel(time)} this week'),
    ];
  }

  /// Picker rows: suggestions by section with an empty search, otherwise
  /// the best matches from everything.
  List<(String?, _Choice)> _results() {
    final query = _sourceQuery;
    if (query.isEmpty) {
      final device = _deviceApps();
      final mostUsed = _mostUsed();
      final shown = {
        for (final c in [...mostUsed, ...device]) c.name,
      };
      return [
        for (final c in mostUsed) ('You use these most', c),
        for (final c in device)
          if (!mostUsed.any((m) => m.name == c.name)) ('On this device', c),
        for (final preset in individualRulePresets)
          if (!shown.contains(preset.name))
            ('Popular', _serviceChoice(serviceNamed(preset.name)!)),
        for (final family in catalogFamilies)
          ('Whole companies', _familyChoice(family)),
      ];
    }
    final device = _choices([
      ...widget.sources,
      ...widget.known,
      ..._windowsApps.keys,
      ..._installed.keys,
      ...?widget.rule?.sources,
    ]);
    // Parse what was typed, not the lowercased query: Android IDs are
    // case-sensitive.
    var typed = _typed(_search.text.trim());
    if (typed != null && !typed.every(blockableSource)) typed = null;
    final matches = [
      for (final match in searchCatalog(query))
        if (match is CatalogFamily)
          _familyChoice(match)
        else if (match is CatalogService)
          device.firstWhere(
            (c) => c.name == match.name,
            orElse: () => _serviceChoice(match),
          ),
    ];
    final names = {for (final c in matches) c.name};
    return [
      if (typed != null)
        (
          null,
          _Choice(
            typed.map(_identifier).join(', '),
            typed,
            typed
                .map(
                  (s) => s.startsWith('web:')
                      ? 'Website'
                      : s.startsWith('android:')
                      ? 'Android app'
                      : 'Windows app',
                )
                .toSet()
                .join(', '),
            typed: true,
          ),
        ),
      for (final c in matches) (null, c),
      for (final c in device)
        if (!names.contains(c.name) &&
            (c.name.toLowerCase().contains(query) ||
                c.sources.any((s) => s.toLowerCase().contains(query))))
          (null, c),
    ];
  }

  /// [source] without its platform, as in "example.com".
  String _identifier(String source) =>
      readableHost(source.substring(source.indexOf(':') + 1));

  /// What a single source is, in words: "Android app", "Windows app" or the
  /// website itself.
  String _kind(String source) => source.startsWith('android:')
      ? 'Android app'
      : source.startsWith('windows:')
      ? 'Windows app'
      : _identifier(source);

  /// Sources grouped by the name people know them by, so "YouTube" is one row
  /// covering its app and websites.
  Map<String, List<String>> _group(Iterable<String> sources) {
    final groups = <String, List<String>>{};
    for (final source in sources) {
      (groups[_appName(source)] ??= []).add(source);
    }
    for (final list in groups.values) {
      list.sort((a, b) => _kindOrder(a).compareTo(_kindOrder(b)));
    }
    return groups;
  }

  int _kindOrder(String s) => s.startsWith('android:')
      ? 0
      : s.startsWith('windows:')
      ? 1
      : 2;

  String _kinds(MapEntry<String, List<String>> group) => group.value
      .map(
        (s) => s.startsWith('web:') && _kind(s) == group.key
            ? 'Website'
            : _kind(s),
      )
      .toSet()
      .join(' · ');

  /// Phones need the width; wider screens indent options under their checkbox.
  bool get _narrow => MediaQuery.sizeOf(context).width < 600;
  double get _indent => _narrow ? 0 : 48;

  bool _isSelected(String source) =>
      _selected.any((selected) => matchesSource(selected, source));

  Future<void> _findWindowsApps({bool browse = false}) async {
    setState(() {
      _loadingApps = true;
      _appsError = null;
    });
    try {
      final List<WindowsApp> apps;
      if (browse) {
        final app = await widget.browseWindowsApp!();
        apps = app == null ? [] : [app];
      } else {
        apps = await widget.loadWindowsApps!();
      }
      if (!mounted) return;
      setState(() {
        for (final app in apps) {
          _windowsApps[app.source.toLowerCase()] = app;
        }
        if (apps.isNotEmpty) {
          _sourceQuery = '';
          _search.clear();
          if (browse) {
            _selected.add(apps.single.source);
            _picks[apps.single.name] = {apps.single.source};
            if (!_nameEdited) _name.text = _autoName();
          }
        } else if (!browse) {
          _appsError = 'No apps found. Use Browse to pick the app instead.';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _appsError = 'Could not find apps: ${errorText(error)}');
      }
    } finally {
      if (mounted) setState(() => _loadingApps = false);
    }
  }

  String _limitLabel(int minutes) => minutes < 60
      ? '$minutes min'
      : minutes % 60 == 0
      ? '${minutes ~/ 60} hr'
      : '${minutes ~/ 60} hr ${minutes % 60} min';

  /// Describes the schedule. A half-edited window (no days, equal times) is
  /// not valid yet, so it is named without details instead of failing.
  String _setTimes() {
    if (_schedules.length != 1) return 'at ${_schedules.length} set times';
    try {
      return 'at set times (${scheduleSummary(context, _schedules.single.save())})';
    } on ArgumentError {
      return 'at set times';
    }
  }

  /// One sentence saying exactly what the rule will do.
  (String, bool) _summary() {
    final unnamed = _name.text.trim().isEmpty;
    final name = unnamed ? 'These apps' : _name.text.trim();
    final minutes = int.tryParse(_minutes.text);
    final weekend = _weekend ? int.tryParse(_weekendMinutes.text) : null;
    final earned =
        widget.earnedTime &&
        (_earnedBlock ?? (_focus || _budget || _scheduled));
    final parts = [
      if (_focus) 'while you focus',
      if (_budget && minutes != null && minutes > 0)
        'after ${_limitLabel(minutes)} a day'
            '${weekend != null && weekend > 0 && weekend != minutes ? ' (${_limitLabel(weekend)} on weekends)' : ''}',
      if (_scheduled) _setTimes(),
    ];
    if (parts.isEmpty && !earned) {
      return ('$name will only be tracked. Nothing is blocked.', true);
    }
    const onEarnedTime =
        'only on time you earned by focusing. You can turn this off in Settings.';
    if (parts.isEmpty) {
      return ('$name ${unnamed ? 'open' : 'opens'} $onEarnedTime', false);
    }
    final joined = parts.length == 1
        ? parts.single
        : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
    return (
      '$name ${unnamed ? 'are' : 'is'} blocked $joined.'
          '${earned ? ' It opens $onEarnedTime' : ''}',
      false,
    );
  }

  Widget _icon(Iterable<String> sources, String name, double size) =>
      widget.iconFor?.call(sources.toList(), name, size) ??
      LetterTile(name, size: size);

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // A whole company reads as one row; partly chosen ones list each app.
    final fullFamilies = [
      for (final family in catalogFamilies)
        if (family.sources.every((s) => namesSource(_selected, s))) family,
    ];
    final inFamilies = {for (final f in fullFamilies) ...f.sources};
    final selectedGroups = _group(
      _selected.where((s) => !inFamilies.contains(s)),
    );
    final desktop = MediaQuery.sizeOf(context).width >= 840;
    final (summary, nothingBlocked) = _summary();
    final title = widget.rule != null
        ? 'Edit rule'
        : widget.preset?.isCategory ?? false
        ? 'Limit ${_lowerFirst(widget.preset!.name)}'
        : widget.preset != null
        ? 'Limit ${widget.preset!.name}'
        : 'New rule';
    final intro = widget.preset?.isCategory ?? false
        ? 'One daily limit shared by all these apps and sites. Remove any you need. Your other rules still apply.'
        : widget.rule == null && widget.preset == null
        ? 'Pick apps and websites, then choose when to block them.'
        : null;
    return Dialog(
      insetPadding: _narrow
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: desktop ? 640 : 540),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(_narrow ? 20 : 24),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.headlineSmall),
                if (intro != null) ...[
                  const SizedBox(height: 6),
                  Text(intro, style: Theme.of(context).textTheme.bodySmall),
                ],
                _sectionTitle('Apps and websites'),
                if (_selected.isEmpty)
                  Text(
                    'Nothing added yet.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                for (final family in fullFamilies)
                  _selectedRow(
                    family.name,
                    family.sources,
                    'All ${family.members.length} ${family.name} services',
                    icon: _icon(['web:${family.host}'], family.name, 32),
                  ),
                for (final group in selectedGroups.entries)
                  _selectedRow(
                    group.key,
                    group.value.toSet(),
                    _kinds(group),
                    icon: _icon(group.value, group.key, 32),
                  ),
                if (_selected.contains('web:google.com'))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      'Google Search also blocks every other Google site, such as Docs, Gmail and Drive.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (!_picking)
                  TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => setState(() => _picking = true),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add another app or website'),
                  )
                else
                  _picker(colors, desktop),
                if (_selected.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Rule name'),
                    onChanged: (_) => setState(() => _nameEdited = true),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Give this rule a name'
                        : v.trim().length > 120
                        ? 'Use up to 120 characters'
                        : null,
                  ),
                ],
                _sectionTitle('Block it'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text("While I'm focusing"),
                  subtitle: const Text(
                    'When the focus timer is running on any of your devices.',
                  ),
                  value: _focus,
                  onChanged: (v) => setState(() {
                    _focus = v ?? false;
                    _blockingEdited = true;
                  }),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('After a daily limit'),
                  subtitle: const Text('Time on all your devices adds up.'),
                  value: _budget,
                  onChanged: (v) => setState(() {
                    _budget = v ?? false;
                    _blockingEdited = true;
                  }),
                ),
                if (_budget) ...[
                  _limitRow(
                    key: const ValueKey('weekday-limits'),
                    days: _weekend ? 'Monday to Friday' : null,
                    choices: _limitChoices,
                    controller: _minutes,
                    custom: _customLimit,
                    onCustom: (custom) => _customLimit = custom,
                  ),
                  Padding(
                    padding: EdgeInsets.only(left: _indent, top: 4),
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Different on weekends'),
                      value: _weekend,
                      onChanged: (v) => setState(() => _weekend = v ?? false),
                    ),
                  ),
                  if (_weekend)
                    _limitRow(
                      key: const ValueKey('weekend-limits'),
                      days: 'Saturday and Sunday',
                      choices: _weekendChoices,
                      controller: _weekendMinutes,
                      custom: _customWeekend,
                      onCustom: (custom) => _customWeekend = custom,
                    ),
                  const SizedBox(height: 8),
                ],
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('At set times'),
                  subtitle: Text(
                    'Even without a timer. Times use ${widget.timezone}.',
                  ),
                  value: _scheduled,
                  onChanged: (v) => setState(() {
                    _scheduled = v ?? false;
                    _blockingEdited = true;
                  }),
                ),
                if (_scheduled)
                  Padding(
                    padding: EdgeInsets.only(left: _indent),
                    child: ScheduleWindowsEditor(
                      drafts: _schedules,
                      onChanged: () => setState(() {}),
                    ),
                  ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Text(
                    summary,
                    key: const ValueKey('rule-summary'),
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: nothingBlocked
                          ? colors.tertiary
                          : colors.onSurface,
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(_error!, style: TextStyle(color: colors.error)),
                  ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: _save,
                      child: const Text('Save rule'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _selectedRow(
    String name,
    Set<String> sources,
    String subtitle, {
    required Widget icon,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        icon,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Remove $name',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => setState(() {
            _selected.removeAll(sources);
            if (!_nameEdited) _name.text = _autoName();
          }),
        ),
      ],
    ),
  );

  Widget _choiceRow(_Choice choice, {bool nested = false}) {
    final all = choice.sources.every(_isSelected);
    final any = choice.sources.any(_isSelected);
    final family = choice.family;
    final open = family != null && _openFamilies.contains(family.name);
    final title = choice.typed && !all
        ? 'Add ${choice.name}'
        : family != null
        ? 'All of ${family.name}'
        : choice.name;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.only(left: nested ? 24 : 0),
          leading: choice.typed
              ? LetterTile(
                  '',
                  size: 28,
                  icon: all ? Icons.check_rounded : Icons.add_rounded,
                )
              : family != null
              ? _icon(['web:${family.host}'], family.name, 28)
              : _icon(choice.sources, choice.name, 28),
          title: Text(title),
          subtitle: Text(
            choice.typed && all ? 'Already in this rule' : choice.subtitle,
            style: const TextStyle(fontSize: 12),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (family != null)
                IconButton(
                  tooltip: open
                      ? 'Hide ${family.name} services'
                      : 'Pick ${family.name} services one by one',
                  icon: Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                  onPressed: () => setState(
                    () => open
                        ? _openFamilies.remove(family.name)
                        : _openFamilies.add(family.name),
                  ),
                ),
              Checkbox(
                semanticLabel: title,
                tristate: true,
                value: all ? true : (any ? null : false),
                onChanged: (_) => _choose(choice, !all),
              ),
            ],
          ),
          onTap: () => _choose(choice, choice.typed || !all),
        ),
        if (open)
          for (final service in family.services)
            _choiceRow(_serviceChoice(service), nested: true),
      ],
    );
  }

  /// Typed entries are added once and the search clears for the next one.
  void _choose(_Choice choice, bool add) {
    _toggle(choice, add);
    if (choice.typed) {
      _search.clear();
      setState(() => _sourceQuery = '');
    }
  }

  Widget _picker(ColorScheme colors, bool desktop) {
    final results = _results();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _search,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Search apps and websites',
              hintText: 'Google, YouTube, a game, example.com',
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (query) =>
                setState(() => _sourceQuery = query.trim().toLowerCase()),
            onSubmitted: (_) {
              if (_sourceQuery.isNotEmpty && results.isNotEmpty) {
                _choose(results.first.$2, true);
              }
            },
          ),
          if (widget.loadWindowsApps != null ||
              widget.browseWindowsApp != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (widget.loadWindowsApps != null)
                  TextButton.icon(
                    onPressed: _loadingApps ? null : () => _findWindowsApps(),
                    icon: const Icon(Icons.desktop_windows_outlined, size: 18),
                    label: Text(
                      _loadingApps ? 'Finding apps…' : 'Show apps on this PC',
                    ),
                  ),
                if (widget.browseWindowsApp != null)
                  TextButton.icon(
                    onPressed: _loadingApps
                        ? null
                        : () => _findWindowsApps(browse: true),
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Browse'),
                  ),
              ],
            ),
            if (_appsError != null)
              Text(_appsError!, style: TextStyle(color: colors.error)),
          ],
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: desktop ? 320 : 280),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (var i = 0; i < results.length; i++) ...[
                  if (results[i].$1 != null &&
                      (i == 0 || results[i - 1].$1 != results[i].$1))
                    Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 2),
                      child: Text(
                        results[i].$1!,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                  _choiceRow(results[i].$2),
                ],
                if (results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _typed(_search.text.trim()) == null
                          ? 'Nothing found. For a website, type its address, like example.com.'
                          : 'Windows and Grindset itself are never blocked.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One row of daily limit choices with its Custom field. [days] names the
  /// days it is for, when the weekend has its own row.
  Widget _limitRow({
    required Key key,
    required String? days,
    required List<int> choices,
    required TextEditingController controller,
    required bool custom,
    required void Function(bool custom) onCustom,
  }) => Padding(
    key: key,
    padding: EdgeInsets.only(left: _indent),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (days != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              days,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final minutes in choices)
              _choice(
                label: _limitLabel(minutes),
                semanticsLabel: days == null
                    ? null
                    : '${_limitLabel(minutes)}, $days',
                selected: !custom && controller.text == '$minutes',
                onSelected: (_) => setState(() {
                  onCustom(false);
                  controller.text = '$minutes';
                }),
              ),
            _choice(
              label: 'Custom',
              semanticsLabel: days == null ? null : 'Custom, $days',
              selected: custom,
              onSelected: (_) => setState(() => onCustom(true)),
            ),
          ],
        ),
        if (custom)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextFormField(
              controller: controller,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: days == null
                    ? 'Minutes a day'
                    : 'Minutes a day, $days',
              ),
              onChanged: (_) => setState(() {}),
              validator: (v) =>
                  (int.tryParse(v ?? '') ?? 0) < 1 ||
                      (int.tryParse(v ?? '') ?? 0) > 1440
                  ? 'Choose 1 to 1440 minutes'
                  : null,
            ),
          ),
      ],
    ),
  );

  /// Outlined when off, brand green when on, so every option reads as tappable.
  Widget _choice({
    required String label,
    String? semanticsLabel,
    required bool selected,
    required ValueChanged<bool> onSelected,
  }) => choiceChip(
    context,
    label: label,
    semanticsLabel: semanticsLabel,
    selected: selected,
    onSelected: onSelected,
  );
}

/// One tappable result: a service, a whole company, an app on this device,
/// or exactly what was typed.
class _Choice {
  const _Choice(
    this.name,
    this.sources,
    this.subtitle, {
    this.family,
    this.typed = false,
  });
  final String name;
  final Set<String> sources;
  final String subtitle;
  final CatalogFamily? family;
  final bool typed;
}

/// "Social media" -> "social media", but "AI chat" keeps its capitals.
String _lowerFirst(String name) =>
    name.length > 1 && name[1] == name[1].toUpperCase() && name[1] != ' '
    ? name
    : name[0].toLowerCase() + name.substring(1);
