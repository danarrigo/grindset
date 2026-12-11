import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DurationDialog extends StatefulWidget {
  const DurationDialog({
    super.key,
    required this.initialMinutes,
    this.title = 'Custom duration',
    this.label = 'Duration in minutes',
    this.max = 1440,
    this.action = 'Set duration',
  });
  final int initialMinutes;
  final String title;
  final String label;
  final int max;
  final String action;
  @override
  State<DurationDialog> createState() => _DurationDialogState();
}

class _DurationDialogState extends State<DurationDialog> {
  late final _input = TextEditingController(text: '${widget.initialMinutes}');
  final _form = GlobalKey<FormState>();
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, int.parse(_input.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _input,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onFieldSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: 'Between 1 and ${widget.max} minutes',
        ),
        validator: (value) {
          final minutes = int.tryParse(value ?? '') ?? 0;
          return minutes < 1 || minutes > widget.max
              ? 'Choose 1 to ${widget.max} minutes'
              : null;
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}
