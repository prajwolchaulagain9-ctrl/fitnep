import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/account.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class ClientBmiCheckInDialog extends ConsumerStatefulWidget {
  const ClientBmiCheckInDialog({
    required this.clientId,
    required this.dueAt,
    required this.heightRequired,
    super.key,
  });

  final String clientId;
  final DateTime dueAt;
  final bool heightRequired;

  @override
  ConsumerState<ClientBmiCheckInDialog> createState() =>
      _ClientBmiCheckInDialogState();
}

class _ClientBmiCheckInDialogState
    extends ConsumerState<ClientBmiCheckInDialog> {
  final _formKey = GlobalKey<FormState>();
  final _weight = TextEditingController();
  final _height = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _weight.dispose();
    _height.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(saveClientBmiCheckInProvider)(
        clientId: widget.clientId,
        dueAt: widget.dueAt,
        weightKg: IntakeField.weight.measurement(_weight.text.trim())!,
        heightCm: widget.heightRequired
            ? IntakeField.height.measurement(_height.text.trim())
            : null,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      if (error is AuthorizationRequestFailure && error.statusCode == 409) {
        ref.invalidate(clientBmiCheckInProvider(widget.clientId));
      }
      setState(() {
        _saving = false;
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not save your check-in. Please try again.';
      });
    }
  }

  Widget _measurementField(
    IntakeField field,
    TextEditingController controller, {
    required IconData icon,
    bool hasNext = false,
  }) => TextFormField(
    controller: controller,
    enabled: !_saving,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textInputAction: hasNext ? TextInputAction.next : TextInputAction.done,
    decoration: InputDecoration(labelText: field.label, prefixIcon: Icon(icon)),
    validator: (value) =>
        validateIntakeField(field, value!.trim(), complete: true),
    onFieldSubmitted: hasNext ? null : (_) => _save(),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: const Text('BMI check-in'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            _measurementField(
              IntakeField.weight,
              _weight,
              icon: Icons.monitor_weight_outlined,
              hasNext: widget.heightRequired,
            ),
            if (widget.heightRequired)
              _measurementField(
                IntakeField.height,
                _height,
                icon: Icons.height_rounded,
              )
            else
              Text(
                'Uses your saved height.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (_error case final message?)
              FitNotice(
                tone: FitTone.danger,
                message: message,
                liveRegion: true,
              ),
            if (_saving)
              const LinearProgressIndicator(
                semanticsLabel: 'Saving BMI check-in',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save check-in'),
        ),
      ],
    ),
  );
}
