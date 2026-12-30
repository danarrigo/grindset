import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// The Focus page's own colours: near-black in dark mode, as before, and a
/// matching light set.
class FocusPalette {
  const FocusPalette._({
    required this.background,
    required this.ink,
    required this.clock,
    required this.muted,
    required this.faint,
    required this.chip,
    required this.stop,
    required this.start,
    required this.startInk,
    required this.warning,
    required this.setup,
  });
  final Color background, ink, clock, muted, faint, chip, stop, start;
  final Color startInk, warning, setup;

  static const dark = FocusPalette._(
    background: Color(0xFF09090A),
    ink: Color(0xFFE5E5EA),
    clock: Colors.white,
    muted: Color(0xFFBFBFC6),
    faint: Color(0xFF8E8E93),
    chip: Color(0xFF1C1C1E),
    stop: Color(0xFF2C2C2E),
    start: Color(0xFF073B1D),
    startInk: Color(0xFF30D158),
    warning: Color(0xFFE5C07B),
    setup: Color(0xFFFF9F0A),
  );
  static const light = FocusPalette._(
    background: Color(0xFFF7F7F9),
    ink: Color(0xFF1D1D1F),
    clock: Color(0xFF1D1D1F),
    muted: Color(0xFF55555B),
    faint: Color(0xFF86868C),
    chip: Color(0xFFE9E9ED),
    stop: Color(0xFFE3E3E8),
    start: Color(0xFFD9F2E1),
    startInk: Color(0xFF176F30),
    warning: Color(0xFF85570D),
    setup: Color(0xFFB25000),
  );

  static FocusPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// Focus hours on the Focus page: on now (with when they end and what they
/// block) or starting later today.
class FocusHoursBanner {
  const FocusHoursBanner({
    required this.title,
    required this.active,
    this.detail,
  });
  final String title;
  final String? detail;
  final bool active;
}

/// Something to fix, shown as a card; tapping it goes where it is fixed.
class FocusNotice {
  const FocusNotice(this.message, {this.onTap, this.warning = true});
  final String message;
  final VoidCallback? onTap;

  /// A warning gets the warning sign; anything else a calm pause sign.
  final bool warning;
}

/// A newer release, offered until downloaded or dismissed.
class FocusUpdate {
  const FocusUpdate({
    required this.version,
    required this.onDownload,
    required this.onDismiss,
  });
  final String version;
  final VoidCallback onDownload;
  final VoidCallback onDismiss;
}

/// How far through a running block, for the bar under the clock.
class FocusProgress {
  const FocusProgress({
    required this.part,
    required this.label,
    required this.detail,
  });

  /// 0 to 1.
  final double part;

  /// What is running, as in "Focus session".
  final String label;

  /// When it ends, as in "ends 5:09 PM".
  final String detail;
}

/// The working surface only. Session state and navigation belong to the app.
class FocusScreen extends StatelessWidget {
  const FocusScreen({
    super.key,
    required this.remaining,
    required this.running,
    required this.actionLabel,
    required this.onAction,
    required this.onMenu,
    this.setupLabel,
    this.onSetup,
    this.status,
    this.showAction = true,
    this.focusHours,
    this.notices = const [],
    this.update,
    this.showBrand = true,
    this.menuButtonKey,
    this.minutes,
    this.durations = const [],
    this.onDuration,
    this.progress,
    this.shut,
    this.today,
    this.earned,
    this.onEarned,
    this.paused = false,
    this.onPause,
    this.onResume,
  });

  final Duration remaining;
  final bool running;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onMenu;

  /// Shown until tracking, blocking and a first rule are set up.
  final String? setupLabel;
  final VoidCallback? onSetup;
  final String? status;

  /// False while Focus hours already block distractions: nothing to start.
  final bool showAction;
  final FocusHoursBanner? focusHours;
  final List<FocusNotice> notices;
  final FocusUpdate? update;
  final bool showBrand;
  final Key? menuButtonKey;

  /// The length picked for the next session, among [durations] to tap.
  /// No choices while something runs.
  final int? minutes;
  final List<int> durations;
  final ValueChanged<int>? onDuration;
  final FocusProgress? progress;

  /// What stays shut: the apps and sites, under the clock.
  final Widget? shut;

  /// Today's focus so far, as in "1 hr 25 min focused · 3 sessions".
  final String? today;

  /// The earned minutes, as in "12 min left · 16 earned today".
  final String? earned;

  /// Explains earned time.
  final VoidCallback? onEarned;

  /// A paused focus session shows [onResume] above its action; a running
  /// one [onPause].
  final bool paused;
  final VoidCallback? onPause;
  final VoidCallback? onResume;

  String get _clock {
    final seconds = (remaining.inMicroseconds / Duration.microsecondsPerSecond)
        .ceil();
    final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    return seconds >= 3600
        ? '${seconds ~/ 3600}:$minutes:$remainder'
        : '${seconds ~/ 60}:$remainder';
  }

  @override
  Widget build(BuildContext context) {
    final p = FocusPalette.of(context);
    final choices = [
      ...durations,
      if (minutes != null && !durations.contains(minutes)) minutes!,
    ]..sort();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: showBrand
                    ? Text(
                        'Grindset',
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.4,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Tooltip(
                message: 'More options',
                excludeFromSemantics: true,
                child: CupertinoButton(
                  key: menuButtonKey,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 48),
                  color: p.chip,
                  borderRadius: BorderRadius.circular(24),
                  onPressed: onMenu,
                  child: Icon(
                    CupertinoIcons.ellipsis,
                    semanticLabel: 'More options',
                    color: p.ink,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  // The clock sits in the room left above the bottom; with
                  // little room everything scrolls instead of overflowing.
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        children: [
                          if (focusHours != null) ...[
                            const SizedBox(height: 12),
                            _FocusHoursCard(banner: focusHours!, palette: p),
                          ],
                          for (final notice in notices) ...[
                            const SizedBox(height: 8),
                            _NoticeCard(notice: notice, palette: p),
                          ],
                          if (update != null) ...[
                            const SizedBox(height: 8),
                            _UpdateCard(update: update!, palette: p),
                          ],
                          const SizedBox(height: 24),
                        ],
                      ),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 430),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                label: progress != null
                                    ? '${progress!.label} remaining'
                                    : running
                                    ? 'Time remaining'
                                    : 'Session duration',
                                value: _clock,
                                child: ExcludeSemantics(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _clock,
                                      style: TextStyle(
                                        color: p.clock,
                                        fontSize: 96,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -4,
                                        height: 1.1,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (status != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  status!,
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                              if (progress != null) ...[
                                const SizedBox(height: 20),
                                _Bar(part: progress!.part, palette: p),
                                const SizedBox(height: 14),
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      progress!.label,
                                      style: TextStyle(
                                        color: p.ink,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      progress!.detail,
                                      style: TextStyle(
                                        color: p.muted,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ],
                                ),
                              ] else if (onDuration != null &&
                                  choices.isNotEmpty) ...[
                                const SizedBox(height: 20),
                                Row(
                                  children: [
                                    for (final (i, choice)
                                        in choices.indexed) ...[
                                      if (i > 0) const SizedBox(width: 8),
                                      Expanded(
                                        child: _DurationChip(
                                          minutes: choice,
                                          selected: choice == minutes,
                                          palette: p,
                                          onTap: () => onDuration!(choice),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                              if (shut != null) ...[
                                const SizedBox(height: 28),
                                shut!,
                              ],
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 32),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 430),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (earned != null) ...[
                                _Fact(
                                  heading: 'Earned',
                                  text: earned!,
                                  palette: p,
                                  onTap: onEarned,
                                ),
                                SizedBox(height: today != null ? 8 : 14),
                              ],
                              if (today != null) ...[
                                _Fact(
                                  heading: 'Today',
                                  text: today!,
                                  palette: p,
                                ),
                                const SizedBox(height: 14),
                              ],
                              if (showAction && paused && onResume != null) ...[
                                CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size.fromHeight(54),
                                  color: p.clock,
                                  borderRadius: BorderRadius.circular(12),
                                  onPressed: onResume,
                                  child: Text(
                                    'Resume',
                                    style: TextStyle(
                                      color: p.background,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ] else if (showAction &&
                                  running &&
                                  onPause != null) ...[
                                CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size.fromHeight(54),
                                  color: p.chip,
                                  borderRadius: BorderRadius.circular(12),
                                  onPressed: onPause,
                                  child: Text(
                                    'Pause',
                                    style: TextStyle(
                                      color: p.ink,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                              if (showAction)
                                running
                                    ? SizedBox(
                                        height: 54,
                                        child: CupertinoButton(
                                          padding: EdgeInsets.zero,
                                          onPressed: onAction,
                                          child: Text(
                                            actionLabel,
                                            style: TextStyle(
                                              color: p.muted,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      )
                                    : CupertinoButton(
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size.fromHeight(54),
                                        color: p.clock,
                                        disabledColor: p.stop,
                                        borderRadius: BorderRadius.circular(12),
                                        onPressed: onAction,
                                        child: Text(
                                          actionLabel,
                                          style: TextStyle(
                                            color: p.background,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                              const SizedBox(height: 12),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (setupLabel != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                minimumSize: const Size(48, 44),
                color: p.chip,
                borderRadius: BorderRadius.circular(22),
                onPressed: onSetup,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.checkmark_circle,
                      color: p.setup,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        setupLabel!,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      CupertinoIcons.chevron_right,
                      color: p.faint,
                      size: 14,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Splits a Focus page fact into its leading figure, shown in green, and the
/// rest. Lines without a figure, or with nothing left to count, have none.
(String, String) factFigure(String text) {
  final end = text.indexOf(' · ');
  final figure = end < 0 ? text : text.substring(0, end);
  if (!RegExp(r'^[1-9]').hasMatch(figure)) return ('', text);
  return (figure, text.substring(figure.length));
}

/// A line above the action: a heading, then what it says.
class _Fact extends StatelessWidget {
  const _Fact({
    required this.heading,
    required this.text,
    required this.palette,
    this.onTap,
  });
  final String heading;
  final String text;
  final FocusPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (figure, rest) = factFigure(text);
    final fact = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$heading  ',
            style: TextStyle(color: palette.ink, fontWeight: FontWeight.w600),
          ),
          if (figure.isNotEmpty)
            TextSpan(
              text: figure,
              style: TextStyle(
                color: palette.startInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          TextSpan(text: rest),
          if (onTap != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  Icons.info_outline,
                  size: 16,
                  color: palette.muted,
                ),
              ),
            ),
        ],
      ),
      style: TextStyle(color: palette.muted, fontSize: 15),
    );
    if (onTap == null) return fact;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: fact,
      ),
    );
  }
}

class _DurationChip extends StatelessWidget {
  const _DurationChip({
    required this.minutes,
    required this.selected,
    required this.palette,
    required this.onTap,
  });
  final int minutes;
  final bool selected;
  final FocusPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? palette.clock : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: selected ? palette.clock : palette.stop,
            width: 1.5,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$minutes min',
            style: TextStyle(
              color: selected ? palette.background : palette.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    ),
  );
}

/// How far through, drawn like the bar on the block screen.
class _Bar extends StatelessWidget {
  const _Bar({required this.part, required this.palette});
  final double part;
  final FocusPalette palette;

  @override
  Widget build(BuildContext context) {
    final clamped = part.isFinite ? part.clamp(0.0, 1.0) : 0.0;
    final done = (clamped * 1000).round();
    return Semantics(
      label: '${(clamped * 100).round()} percent through',
      child: SizedBox(
        height: 10,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (done > 0)
              Expanded(
                flex: done,
                child: ColoredBox(color: palette.startInk),
              ),
            if (done > 0 && done < 1000) const SizedBox(width: 3),
            if (done < 1000)
              Expanded(
                flex: 1000 - done,
                child: ColoredBox(color: palette.stop),
              ),
          ],
        ),
      ),
    );
  }
}

class _FocusHoursCard extends StatelessWidget {
  const _FocusHoursCard({required this.banner, required this.palette});
  final FocusHoursBanner banner;
  final FocusPalette palette;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 430),
    child: Container(
      key: const ValueKey('focus-hours-banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: banner.active ? palette.start : palette.chip,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: banner.active ? palette.startInk : palette.faint,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  banner.title,
                  style: TextStyle(
                    color: banner.active ? palette.startInk : palette.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (banner.detail != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    banner.detail!,
                    style: TextStyle(
                      color: banner.active ? palette.ink : palette.muted,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.update, required this.palette});
  final FocusUpdate update;
  final FocusPalette palette;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 430),
    child: Container(
      key: const ValueKey('focus-update-card'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 2, 2, 12),
      decoration: BoxDecoration(
        color: palette.chip,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Grindset ${update.version} is available',
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: update.onDismiss,
                child: Icon(
                  CupertinoIcons.xmark,
                  semanticLabel: 'Dismiss update',
                  color: palette.faint,
                  size: 16,
                ),
              ),
            ],
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            minimumSize: const Size(48, 40),
            color: palette.clock,
            borderRadius: BorderRadius.circular(10),
            onPressed: update.onDownload,
            child: Text(
              'Download update',
              style: TextStyle(
                color: palette.background,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice, required this.palette});
  final FocusNotice notice;
  final FocusPalette palette;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 430),
    child: CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(48, 44),
      onPressed: notice.onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        decoration: BoxDecoration(
          color: palette.chip,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(
              notice.warning
                  ? CupertinoIcons.exclamationmark_triangle_fill
                  : CupertinoIcons.pause_circle_fill,
              color: notice.warning ? palette.warning : palette.faint,
              size: 17,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                notice.message,
                style: TextStyle(color: palette.ink, fontSize: 13, height: 1.3),
              ),
            ),
            if (notice.onTap != null) ...[
              const SizedBox(width: 6),
              Icon(
                CupertinoIcons.chevron_right,
                color: palette.faint,
                size: 14,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
