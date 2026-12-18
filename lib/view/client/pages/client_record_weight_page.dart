import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/weight_record.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../view/theme/app_theme.dart';
import '../../../repo/client/weight_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/weight_history.dart';
import '../../../viewmodel/client/weight_queue_controller.dart';
import '../../../viewmodel/client/weight_record.dart';
import '../../../viewmodel/shared/connection_status.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Screen for recording a client's weight for a chosen day.
///
/// Follows the existing FitNep design system ([AppPage], [FitCard],
/// [FilledButton], themed [InputDecoration]) and reuses the existing
/// [weightRepositoryProvider] to persist to Firestore.
///
/// When the device is offline, the record is saved to a local queue and
/// synchronized to Firestore when the connection returns.
///
/// Before saving, the page checks whether a weight record already exists for
/// the selected date. If one exists, a confirmation dialog is shown so the
/// client can choose to replace it or cancel.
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

    final newWeight = double.parse(_weightController.text.trim());
    final now = DateTime.now().toUtc();
    final connection = ref.read(connectionStatusProvider);

    setState(() => _saving = true);
    try {
      // When offline, queue the record locally for later synchronization.
      if (connection != ConnectionStatus.online) {
        final record = WeightRecord(
          id: weightRecordDateId(DateTime.parse(_selectedDate)),
          clientId: widget.clientId,
          weightKg: newWeight,
          measurementDate: _selectedDate,
          source: WeightRecordSource.client,
          createdAt: now,
          updatedAt: now,
          enteredBy: widget.clientId,
          syncStatus: WeightRecordSyncStatus.pending,
        );
        await ref.read(weightQueueControllerProvider(widget.clientId).notifier)
            .queue(record);
        if (!mounted) return;
        _weightController.clear();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Saved locally. Will sync when online.'),
            ),
          );
        _refreshWeightHistory();
        context.pop(true);
        return;
      }

      // Online: check whether a record already exists for the selected date.
      final exists = await ref
          .read(weightRepositoryProvider)
          .weightRecordExists(widget.clientId, _selectedDate);

      if (!exists) {
        await ref.read(weightRecordControllerProvider)(
          clientId: widget.clientId,
          weightKg: newWeight,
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
        _refreshWeightHistory();
        context.pop(true);
        return;
      }

      // A record already exists: fetch it so the confirmation dialog can show
      // the existing weight alongside the new one.
      final existing = await ref
          .read(weightRepositoryProvider)
          .getWeightForDate(widget.clientId, _selectedDate);
      if (!mounted) return;

      final shouldReplace = await _showReplaceConfirmation(
        existingWeight: existing?.weightKg ?? 0.0,
        newWeight: newWeight,
        date: _selectedDate,
      );
      if (!mounted || shouldReplace != true) return;

      await ref.read(replaceWeightRecordControllerProvider)(
        clientId: widget.clientId,
        weightKg: newWeight,
        measurementDate: _selectedDate,
        enteredBy: widget.clientId,
        previousRecord: existing!,
      );
      if (!mounted) return;
      _weightController.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Weight replaced successfully.')),
        );
      _refreshWeightHistory();
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      // If the failure is a connection problem, queue the record locally
      // instead of showing a hard error.
      if (_isConnectionError(error)) {
        final record = WeightRecord(
          id: weightRecordDateId(DateTime.parse(_selectedDate)),
          clientId: widget.clientId,
          weightKg: newWeight,
          measurementDate: _selectedDate,
          source: WeightRecordSource.client,
          createdAt: now,
          updatedAt: now,
          enteredBy: widget.clientId,
          syncStatus: WeightRecordSyncStatus.pending,
        );
        await ref
            .read(weightQueueControllerProvider(widget.clientId).notifier)
            .queue(record);
        if (!mounted) return;
        _weightController.clear();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Saved locally. Will sync when online.'),
            ),
          );
        _refreshWeightHistory();
        context.pop(true);
        return;
      }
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

  bool _isConnectionError(Object error) {
    return error is FirebaseAuthException &&
        error.code == 'network-request-failed';
  }

  /// Shows a confirmation dialog when a weight record already exists for the
  /// date. Returns `true` when the client taps Replace, `false` when they tap
  /// Cancel or dismiss the dialog.
  Future<bool?> _showReplaceConfirmation({
    required double existingWeight,
    required double newWeight,
    required String date,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Replace existing weight?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A weight of ${_formatWeight(existingWeight)} kg is already '
                'recorded for $date.',
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Existing: '),
                  Text(
                    '${_formatWeight(existingWeight)} kg',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Text('New: '),
                  Text(
                    '${_formatWeight(newWeight)} kg',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Replace'),
            ),
          ],
        );
      },
    );
  }

  void _refreshWeightHistory() {
    ref.invalidate(clientWeightHistoryProvider(widget.clientId));
    ref.invalidate(weightHistoryProvider(widget.clientId));
    ref.invalidate(latestWeightProvider(widget.clientId));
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

  String _formatWeight(double weight) {
    return weight == weight.roundToDouble()
        ? weight.toStringAsFixed(0)
        : weight.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connection = ref.watch(connectionStatusProvider);
    final isOffline = connection != ConnectionStatus.online;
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
                if (isOffline) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.cloud_off, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'You are offline. This weight will be saved '
                          'locally and synced when you reconnect.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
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
