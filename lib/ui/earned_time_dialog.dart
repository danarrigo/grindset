import 'package:flutter/material.dart';

/// Spends time focus earned on a blocked app: pops the minutes chosen, 0 to
/// ask the AI instead, or null.
class EarnedTimeDialog extends StatefulWidget {
  const EarnedTimeDialog({
    super.key,
    required this.name,
    required this.left,
    this.canAskAi = false,
  });

  final String name;

  /// Minutes earned and not yet spent today.
  final int left;
  final bool canAskAi;

  @override
  State<EarnedTimeDialog> createState() => _EarnedTimeDialogState();
}

class _EarnedTimeDialogState extends State<EarnedTimeDialog> {
  late final List<int> _choices = [
    for (final m in const [5, 10, 15, 30])
      if (m < widget.left) m,
    widget.left.clamp(1, 30),
  ];
  late int _minutes = _choices.first;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('earned-time'),
      title: Text('Open ${widget.name}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'You earned ${widget.left} min today by focusing. '
            '${widget.name} opens for the time you choose, then it\'s '
            'blocked again.',
            style: TextStyle(color: colors.onSurfaceVariant, height: 1.45),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in _choices)
                ChoiceChip(
                  label: Text('$m min'),
                  selected: m == _minutes,
                  onSelected: (_) => setState(() => _minutes = m),
                ),
            ],
          ),
          if (widget.canAskAi) ...[
            const SizedBox(height: 8),
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 48),
                alignment: Alignment.centerLeft,
              ),
              onPressed: () => Navigator.pop(context, 0),
              child: const Text('Ask AI instead'),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('earned-open'),
          onPressed: () => Navigator.pop(context, _minutes),
          child: Text('Open for $_minutes min'),
        ),
      ],
    );
  }
}
