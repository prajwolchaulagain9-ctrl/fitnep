import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/weight_record.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/weight_record.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Screen for recording a client's weight for a chosen day.
///
/// Follows the existing FitNep design system ([AppPage], [FitCard],
/// [FilledButton], themed [InputDecoration]) and reuses the existing
/// [weightRecordControllerProvider] to persist to Firestore.
class ClientRecordWeightPage extends ConsumerStatefulWidget {
  const ClientRecordWeightPage({required this.clientId, super.key});

  /// The authenticated client's Firebase UID (passed from the route, never
  /// hardcoded).
  final String clientId;

  @override
  ConsumerState<ClientRecordWeightPage> createState() =>
      _ClientRecordWeightPageState();
}

class _ClientRecordWeightPageState extends ConsumerState<ClientRecordWeightPage> {
  final _weightController = TextEditingController();
  String _selectedDate = weightRecordDateId(DateTime.now());
  bool _saving = false;

  @override
  void dispose() {
    _weightController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Validate weight input before attempting to save.
    final weightValidation = validateWeight(_weightController.text);
    if (!weightValidation.isValid) {
      _showMessage(weightValidation.message);
      return;
    }
    // Validate the measurement date (not in the future).
    final dateValidation = validateMeasurementDate(_selectedDate);
    if (!dateValidation.isValid) {
      _showMessage(dateValidation.message);
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(weightRecordControllerProvider)(
        clientId: widget.clientId,
        weightKg: double.parse(_weightController.text.trim()),
        measurementDate: _selectedDate,
        enteredBy: widget.clientId,
      );
      if (!mounted) return;
      _weightController.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Weight saved successfully.')),
        );
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(friendlyErrorMessage(error, action: 'save weight')),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: nepalWallClock(now),
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = weightRecordDateId(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppPage(
      title: 'Record weight',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(
                  'Record your weight',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Enter your weight in kilograms and the date it was measured.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _weightController,
                  decoration: const InputDecoration(
                    labelText: 'Weight (kg)',
                    hintText: '70',
                    border: OutlineInputBorder(),
                    suffixText: 'kg',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.calendar_today_outlined),
                  title: const Text('Measurement date'),
                  subtitle: Text(_selectedDate),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _pickDate,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save weight'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
