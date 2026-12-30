import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/rule_presets.dart';
import '../core/service_catalog.dart';
import 'error_text.dart';
import 'focus_screen.dart';
import 'source_label.dart';
import 'tracking_health_panel.dart';

/// First launch: what Grindset does, what to limit, the permissions rules
/// need, then optional extras. Shown once; every step can be skipped.
class Onboarding extends StatefulWidget {
  const Onboarding({
    super.key,
    required this.controller,
    required this.onTracking,
    required this.onDone,
    this.onAppBlocking,
    this.onInstantBlocking,
    this.onFocusHours,
    this.onBrowser,
    this.onSignIn,
    this.onHaveAccount,
    this.signedIn = false,
  });

  final AppController controller;
  final VoidCallback onTracking;
  final VoidCallback? onAppBlocking;
  final VoidCallback? onInstantBlocking;
  final VoidCallback? onFocusHours;

  /// Pairs the browser extension (Windows).
  final VoidCallback? onBrowser;

  /// Opens sign-in over this screen.
  final VoidCallback? onSignIn;

  /// Signs in to an existing account; true once signed in. Its rules come
  /// from the account, so picking apps is skipped.
  final Future<bool> Function()? onHaveAccount;
  final bool signedIn;
  final VoidCallback onDone;

  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  static const _limits = <(String, int?)>[
    ('15 min', 15),
    ('30 min', 30),
    ('1 hr', 60),
    ('None', null),
  ];
  var _step = 0;
  final _picked = <String>{};
  int? _minutes = 30;
  bool _saving = false;

  AppController get c => widget.controller;

  /// No permissions step where tracking is unsupported (tests, previews).
  int get _steps => c.tracker.supported ? 4 : 3;

  int get _screen => !c.tracker.supported && _step >= 2 ? _step + 1 : _step;

  List<RulePreset> get _presets => [
    for (final preset in individualRulePresets)
      if (preset.sources.any(
        (s) => c.tracker.isAndroid
            ? s.startsWith('android:')
            : s.startsWith('web:') || s.startsWith('windows:'),
      ))
        preset,
  ].take(12).toList();

  /// Whole groups sharing one limit. The rest are in Rules > Add.
  static final _groups = [
    for (final name in const [
      'Social media',
      'Video and streaming',
      'Games',
      'Shopping',
    ])
      categoryPresets.firstWhere((preset) => preset.name == name),
  ];

  /// The picked group that already includes [preset], if any.
  RulePreset? _groupOf(RulePreset preset) => _groups
      .where(
        (group) =>
            _picked.contains(group.name) &&
            preset.sources.every(group.sources.contains),
      )
      .firstOrNull;

  Future<void> _haveAccount() async {
    setState(() => _saving = true);
    try {
      final signedIn = await widget.onHaveAccount!();
      // Straight to permissions, which every device still needs.
      if (signedIn && mounted) setState(() => _step = 2);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _next() async {
    if (_screen == 1 && _picked.isNotEmpty) {
      setState(() => _saving = true);
      try {
        final covered = [
          for (final preset in _presets)
            if (_groupOf(preset) != null) preset.name,
        ];
        _picked.removeAll(covered);
        for (final preset in [..._groups, ..._presets]) {
          if (!_picked.contains(preset.name)) continue;
          await c.addStarterRule(preset.name, preset.sources, _minutes);
          // Saved, so not again if a later one fails.
          _picked.remove(preset.name);
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(errorText(error))));
        }
        return;
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }
    if (!mounted) return;
    if (_step == _steps - 1) {
      widget.onDone();
    } else {
      setState(() => _step++);
    }
  }

  /// What the continue button says on the picking step.
  String get _limitLabel {
    final groups = _groups.where((g) => _picked.contains(g.name)).length;
    final apps = _presets
        .where((p) => _picked.contains(p.name) && _groupOf(p) == null)
        .length;
    String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    if (groups == 0 && apps == 0) return 'Continue';
    if (groups == 0) return 'Limit ${count(apps, 'app')}';
    if (apps == 0) return 'Limit ${count(groups, 'group')}';
    return 'Limit ${count(groups, 'group')} and ${count(apps, 'app')}';
  }

  static const _wideBreakpoint = 840.0;

  String get _nextLabel => _step == 0
      ? 'Get started'
      : _step == _steps - 1
      ? 'Start focusing'
      : _screen == 1
      ? _limitLabel
      : 'Continue';

  Widget _nextButton({required bool wide}) => FilledButton(
    key: const ValueKey('onboarding-next'),
    style: FilledButton.styleFrom(
      minimumSize: wide ? const Size(0, 48) : const Size.fromHeight(54),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      textStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: wide ? 15 : 16,
        fontWeight: FontWeight.w600,
      ),
    ),
    onPressed: _saving ? null : _next,
    child: Text(_nextLabel),
  );

  Widget? _secondaryButton() {
    if (_step == 0) {
      return widget.onHaveAccount == null
          ? null
          : TextButton(
              onPressed: _saving ? null : _haveAccount,
              child: const Text('I already have an account'),
            );
    }
    if (_step == _steps - 1) return null;
    return TextButton(
      onPressed: _saving
          ? null
          : () => setState(() {
              _picked.clear();
              _step++;
            }),
      child: const Text('Skip for now'),
    );
  }

  Widget _progress(ColorScheme colors) => Semantics(
    label: 'Step ${_step + 1} of $_steps',
    child: ExcludeSemantics(
      child: Row(
        children: [
          for (var i = 0; i < _steps; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                height: 4,
                decoration: BoxDecoration(
                  color: i <= _step
                      ? colors.primary
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  ThemeData _accentTheme(ThemeData base) {
    final colors = base.colorScheme;
    return base.copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: colors.primary),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = _accentTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= _wideBreakpoint
                ? _wideLayout(context, box)
                : _narrowLayout(context),
          ),
        ),
      ),
    );
  }

  Widget _narrowLayout(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final page = _page(context, columns: 4);
    final secondary = _secondaryButton();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_step > 0) _progress(colors),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, .96, 1],
                      colors: [Colors.black, Colors.black, Colors.transparent],
                    ).createShader(bounds),
                    child: SingleChildScrollView(
                      key: ValueKey('onboarding-$_step'),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box.maxHeight),
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: _step == 0 ? 8 : 24,
                            bottom: 16,
                          ),
                          child: Align(
                            alignment: _step == 0
                                ? Alignment.center
                                : Alignment.topCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_step == 0) ...[
                                  page.body,
                                  const SizedBox(height: 32),
                                ],
                                _heading(
                                  context,
                                  page.title,
                                  page.subtitle,
                                  bottom: _step == 0 ? 0 : 20,
                                ),
                                if (_step != 0) page.body,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _nextButton(wide: false),
              const SizedBox(height: 4),
              SizedBox(height: 44, child: secondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wideLayout(BuildContext context, BoxConstraints box) {
    final colors = Theme.of(context).colorScheme;
    final page = _page(context, columns: 6);
    final secondary = _secondaryButton();
    final height = (box.maxHeight - 48).clamp(0.0, 580.0);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: SizedBox(
            height: height,
            child: Container(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(28),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(27),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(40, 36, 32, 36),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 4,
                              width: 160,
                              child: _step > 0 ? _progress(colors) : null,
                            ),
                            Expanded(
                              child: Center(
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _heading(
                                        context,
                                        page.title,
                                        page.subtitle,
                                        size: _step == 0 ? 36 : 30,
                                        bottom: 28,
                                      ),
                                      _nextButton(wide: true),
                                      if (secondary != null) ...[
                                        const SizedBox(height: 4),
                                        secondary,
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 5,
                      child: ColoredBox(
                        color: colors.surfaceContainerHighest.withValues(
                          alpha: .45,
                        ),
                        child: LayoutBuilder(
                          builder: (context, panel) => SingleChildScrollView(
                            key: ValueKey('onboarding-$_step'),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: panel.maxHeight,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: _step == 0 ? 340 : 480,
                                    ),
                                    child: page.body,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  ({String title, String subtitle, Widget body}) _page(
    BuildContext context, {
    required int columns,
  }) => switch (_screen) {
    0 => (
      title: 'Less scrolling.\nMore done.',
      subtitle: 'Lock in, and the apps that pull you away stay shut until you\'re done. On your phone and your PC.',
      body: _Preview(controller: c, apps: _presets.take(3).toList()),
    ),
    1 => (
      title: 'What pulls\nyou away?',
      subtitle: c.earnedTimeEnabled
          ? 'Tap the ones that eat your time. They open only on time you earn by focusing: ${c.focusPerEarnedMinute == 1 ? '1 minute' : '${c.focusPerEarnedMinute} minutes'} of focus earns 1.'
          : 'Tap the ones that eat your time. They are blocked while you focus.',
      body: _distractions(context, columns),
    ),
    2 => (
      title: 'Let Grindset see apps',
      subtitle: c.tracker.isAndroid
          ? 'Rules can only work once Grindset can tell which app is open and cover it when it is blocked.'
          : 'Rules can only work once Grindset can tell which app is open. It starts with Windows and stays in the tray.',
      body: _permissions(context),
    ),
    _ => (
      title: 'A few extras',
      subtitle: 'All optional. You can find them later in Settings.',
      body: _extras(context),
    ),
  };

  Widget _heading(
    BuildContext context,
    String title,
    String subtitle, {
    double size = 30,
    double bottom = 20,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w700,
            letterSpacing: -size * .037,
            height: 1.1,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: colors.onSurfaceVariant,
          ),
        ),
        SizedBox(height: bottom),
      ],
    );
  }

  Widget _distractions(BuildContext context, int columns) {
    final colors = Theme.of(context).colorScheme;
    final green = FocusPalette.of(context);
    void toggle(String name) => setState(
      () => _picked.contains(name) ? _picked.remove(name) : _picked.add(name),
    );
    final anyCovered = _presets.any((preset) => _groupOf(preset) != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final width = (box.maxWidth - (columns - 1) * 8) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 10,
              children: [
                for (final preset in _presets)
                  SizedBox(
                    width: width,
                    child: _AppPick(
                      key: ValueKey('pick-${preset.name}'),
                      controller: c,
                      preset: preset,
                      selected:
                          _picked.contains(preset.name) ||
                          _groupOf(preset) != null,
                      group: _groupOf(preset)?.name,
                      onTap: () => toggle(preset.name),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        const _Heading('Or whole groups'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final group in _groups)
              FilterChip(
                visualDensity: VisualDensity.compact,
                labelStyle: const TextStyle(fontSize: 13),
                label: Text(group.name),
                selected: _picked.contains(group.name),
                selectedColor: green.start,
                checkmarkColor: colors.primary,
                side: BorderSide(
                  color: _picked.contains(group.name)
                      ? colors.primary
                      : colors.outlineVariant,
                ),
                onSelected: (_) => toggle(group.name),
              ),
          ],
        ),
        if (anyCovered) ...[
          const SizedBox(height: 10),
          Text(
            'Apps in a group you picked share its limit.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 20),
        const _Heading('Daily allowance'),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int?>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              selectedBackgroundColor: green.start,
              selectedForegroundColor: green.startInk,
            ),
            segments: [
              for (final (label, minutes) in _limits)
                ButtonSegment(value: minutes, label: Text(label)),
            ],
            selected: {_minutes},
            onSelectionChanged: (value) =>
                setState(() => _minutes = value.first),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          switch ((c.earnedTimeEnabled, _minutes)) {
            (true, null) =>
              'No daily limit. They still open only on time you earn.',
            (true, _) => 'Each app gets at most this much a day, and each group this much for all its apps. Change it later in Rules.',
            (false, null) => 'Only blocked while you focus.',
            (false, _) => 'Each app gets this much a day, and each group this much for all its apps. Change it later in Rules.',
          },
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _permissions(BuildContext context) {
    final steps = setupSteps(
      c,
      onTracking: widget.onTracking,
      onAppBlocking: widget.onAppBlocking,
      onInstantBlocking: widget.onInstantBlocking,
    ).where((s) => s.title != 'Rules' && s.title != 'Browser extension');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final step in steps)
          _Row(
            done: step.done,
            title: step.title,
            body: step.status,
            action: step.action,
            onAction: step.onAction,
          ),
        const SizedBox(height: 8),
        Text(
          'Grindset never sees your screen, what you type, or page contents.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _extras(BuildContext context) {
    final hours = c.focusHours.isNotEmpty;
    final paired = setupSteps(c)
        .any((s) => s.title == 'Browser extension' && s.done);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.onFocusHours != null)
          _Row(
            done: hours,
            title: 'Lock hours',
            body: hours
                ? 'On. Distractions are blocked at your set times.'
                : 'Block distractions automatically at set times.',
            action: hours ? 'Change' : 'Set up',
            onAction: widget.onFocusHours,
          ),
        if (widget.onBrowser != null)
          _Row(
            done: paired,
            title: 'Browser extension',
            body: paired
                ? 'Connected.'
                : 'Websites are blocked without it. With it, a blocked site shows a block page instead of its tab closing.',
            action: paired ? null : 'Pair',
            onAction: widget.onBrowser,
          ),
        if (widget.onSignIn != null)
          _Row(
            done: widget.signedIn,
            title: 'Sync your devices',
            body: widget.signedIn ? 'Signed in.' : 'Sign in so rules and daily limits are shared between your phone and PC.',
            action: widget.signedIn ? null : 'Sign in',
            onAction: widget.onSignIn,
          ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
  );
}

/// One app to tap: its real icon, a check once picked.
class _AppPick extends StatelessWidget {
  const _AppPick({
    super.key,
    required this.controller,
    required this.preset,
    required this.selected,
    required this.group,
    required this.onTap,
  });
  final AppController controller;
  final RulePreset preset;
  final bool selected;

  /// The picked group that includes it: shown included, not tappable.
  final String? group;
  final VoidCallback onTap;

  bool get covered => group != null;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      enabled: !covered,
      label: covered ? '${preset.name}, in $group' : preset.name,
      excludeSemantics: true,
      child: InkWell(
        onTap: covered ? null : onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  SourceIcon(
                    controller: controller,
                    sources: preset.sources.toList(),
                    name: preset.name,
                    size: 40,
                  ),
                  Positioned(
                    right: -4,
                    bottom: -4,
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutBack,
                      scale: selected ? 1 : 0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: covered ? colors.outline : colors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            width: 2,
                          ),
                        ),
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  preset.name,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected
                        ? colors.onSurface
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (covered)
                Text(
                  'in $group',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What Grindset does, shown rather than told: a small Focus page with the
/// apps it keeps shut.
class _Preview extends StatelessWidget {
  const _Preview({required this.controller, required this.apps});
  final AppController controller;
  final List<RulePreset> apps;

  @override
  Widget build(BuildContext context) {
    final p = FocusPalette.of(context);
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: p.background,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '24:13',
                style: TextStyle(
                  color: p.clock,
                  fontSize: 76,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -3,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 600, child: ColoredBox(color: p.startInk)),
                  const SizedBox(width: 3),
                  Expanded(flex: 400, child: ColoredBox(color: p.stop)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  'Focus session',
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'ends 10:25 AM',
                  style: TextStyle(color: p.muted, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final app in apps)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    SourceIcon(
                      controller: controller,
                      sources: app.sources.toList(),
                      name: app.name,
                      size: 30,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        app.name,
                        style: TextStyle(color: p.ink, fontSize: 15),
                      ),
                    ),
                    Icon(Icons.lock_rounded, color: p.startInk, size: 18),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.done,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });
  final bool done;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final green = FocusPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.circle_outlined,
            color: done ? colors.primary : colors.outline,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (action != null && onAction != null) ...[
            const SizedBox(width: 8),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: green.start,
                foregroundColor: green.startInk,
              ),
              onPressed: onAction,
              child: Text(action!),
            ),
          ],
        ],
      ),
    );
  }
}
