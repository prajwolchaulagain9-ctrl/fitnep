import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// Asks an admin why a client account is being deactivated. Returns the
/// reason, or null when the dialog was cancelled.
Future<String?> showDeactivationDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (_) => const _DeactivationDialog(),
    );

class _DeactivationDialog extends StatefulWidget {
  const _DeactivationDialog();

  @override
  State<_DeactivationDialog> createState() => _DeactivationDialogState();
}

class _DeactivationDialogState extends State<_DeactivationDialog> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.of(context).pop(_controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Deactivate account?'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.lg,
          children: [
            const FitNotice(
              tone: FitTone.danger,
              title: 'This will not delete the account.',
              message:
                  'All client data, payment records and history will be '
                  'preserved. The client will lose access to the app.',
            ),
            TextFormField(
              controller: _controller,
              maxLines: 3,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'Reason for deactivation',
                hintText:
                    'e.g. Non-payment, violation of terms, client request',
                alignLabelWithHint: true,
              ),
              validator: (value) {
                final reason = value?.trim() ?? '';
                if (reason.isEmpty) {
                  return 'Please provide a reason for deactivation.';
                }
                if (reason.length < 10) {
                  return 'Reason must be at least 10 characters.';
                }
                return null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        // Waits for a reason, as before: an empty one is never sent.
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            style: destructiveButtonStyle(context),
            onPressed: value.text.trim().isEmpty ? null : _submit,
            child: const Text('Deactivate'),
          ),
        ),
      ],
    );
  }
}
