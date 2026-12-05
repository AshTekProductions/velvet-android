import 'package:material_ui/material_ui.dart';

import '../theme/velvet_theme.dart';
import 'velvet_button.dart';

/// Explicit confirmation for destructive or consequential actions.
/// Never used for the emergency stop.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
  String cancelLabel = 'Cancel',
}) async {
  final bool? result = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) {
      final VelvetStyle style = VelvetStyle.of(context);
      return AlertDialog(
        title: Text(title, style: style.text.heading),
        content: SingleChildScrollView(
          child: Text(message, style: style.text.body),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: <Widget>[
          Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              VelvetButton(
                label: confirmLabel,
                kind: destructive
                    ? VelvetButtonKind.destructive
                    : VelvetButtonKind.primary,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              const SizedBox(height: 8),
              VelvetButton(
                label: cancelLabel,
                kind: VelvetButtonKind.quiet,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Text input dialog (profile names, backup passwords).
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  bool obscure = false,
  String confirmLabel = 'Save',
  String? Function(String)? validate,
  int? maxLength,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => _PromptDialog(
      title: title,
      label: label,
      initial: initial,
      obscure: obscure,
      confirmLabel: confirmLabel,
      validate: validate,
      maxLength: maxLength,
    ),
  );
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.obscure,
    required this.confirmLabel,
    required this.validate,
    required this.maxLength,
  });

  final String title;
  final String label;
  final String initial;
  final bool obscure;
  final String confirmLabel;
  final String? Function(String)? validate;
  final int? maxLength;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error = widget.validate?.call(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return AlertDialog(
      title: Text(widget.title, style: style.text.heading),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: widget.obscure,
        enableSuggestions: !widget.obscure,
        autocorrect: false,
        maxLength: widget.maxLength,
        style: style.text.body,
        decoration: InputDecoration(labelText: widget.label, errorText: _error),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            VelvetButton(
              label: widget.confirmLabel,
              kind: VelvetButtonKind.primary,
              onPressed: _submit,
            ),
            const SizedBox(height: 8),
            VelvetButton(
              label: 'Cancel',
              kind: VelvetButtonKind.quiet,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }
}

void showVelvetMessage(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
