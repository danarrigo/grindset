import 'package:flutter/material.dart';

import 'error_text.dart';

/// The AI unlock check: a reason an AI judges before it opens a blocked app
/// or site. Pops the reason, or null when cancelled.
class UnlockPauseDialog extends StatefulWidget {
  const UnlockPauseDialog({
    super.key,
    required this.what,
    required this.because,
    required this.judge,
    required this.opened,
  });

  /// What is being unlocked, as in "open Discord".
  final String what;

  /// Why it is blocked, as in "during Lock hours".
  final String because;

  /// Asks an AI whether the reason is good enough. May throw an exception
  /// whose message is for people.
  final Future<({bool allow, String message, int? minutes})> Function(
    String reason,
  )
  judge;

  /// When the AI agrees: what is open, for how long, and the button that
  /// goes there, from the minutes it gave.
  final ({String title, String detail, String action}) Function(int minutes)
  opened;

  @override
  State<UnlockPauseDialog> createState() => _UnlockPauseDialogState();
}

class _UnlockPauseDialogState extends State<UnlockPauseDialog> {
  static const _maxReason = 120;
  final _reason = TextEditingController();
  bool _checking = false;

  /// The AI's answer or why there is none, shown under the reason.
  String? _verdict;

  /// The AI agreed: its minutes and what it said.
  ({int minutes, String message})? _granted;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final reason = _reason.text.trim();
    setState(() {
      _checking = true;
      _verdict = null;
    });
    try {
      final verdict = await widget.judge(reason);
      if (!mounted) return;
      setState(() {
        if (verdict.allow) {
          _granted = (minutes: verdict.minutes ?? 0, message: verdict.message);
        } else {
          _verdict = verdict.message.isEmpty
              ? 'Not this time.'
              : verdict.message;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _verdict = errorText(error));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final granted = _granted;
    if (granted != null) {
      final opened = widget.opened(granted.minutes);
      return AlertDialog(
        key: const ValueKey('unlock-granted'),
        scrollable: true,
        title: Text(opened.title),
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                opened.detail,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (granted.message.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  granted.message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            key: const ValueKey('unlock-open'),
            onPressed: () => Navigator.pop(context, _reason.text.trim()),
            child: Text(opened.action),
          ),
        ],
      );
    }
    final ready = _reason.text.trim().isNotEmpty && !_checking;
    return AlertDialog(
      scrollable: true,
      title: const Text('Why do you need this?'),
      // Narrow enough to read on a wide desktop window.
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Blocking is on ${widget.because}. Before you ${widget.what}, say why.'
              ' An AI reads your reason and decides.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('unlock-reason'),
              controller: _reason,
              autofocus: true,
              maxLength: _maxReason,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Reason',
                hintText: 'For example: a tutorial for work',
                counterText: _reason.text.length >= _maxReason - 20 ? null : '',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (_verdict != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _verdict!,
                  key: const ValueKey('unlock-verdict'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Never mind'),
        ),
        FilledButton(
          key: const ValueKey('unlock-continue'),
          onPressed: ready ? _continue : null,
          child: Text(_checking ? 'Asking AI…' : 'Ask AI'),
        ),
      ],
    );
  }
}
