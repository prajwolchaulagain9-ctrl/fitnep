import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/water_intake.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/water_intake.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The client's daily water intake tracker. Clients log water amounts and see
/// progress toward the daily target.
class ClientWaterIntakePage extends ConsumerStatefulWidget {
  const ClientWaterIntakePage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientWaterIntakePage> createState() =>
      _ClientWaterIntakePageState();
}

class _ClientWaterIntakePageState extends ConsumerState<ClientWaterIntakePage> {
  final _amountController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String get _selectedDate =>
      nepalWallClock(DateTime.now()).toIso8601String().substring(0, 10);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FitAppBar(title: 'Water intake'),
      body: FitPageScroll(
        children: [
          WaterIntakeGoalCard(clientId: widget.clientId, date: _selectedDate),
          const SizedBox(height: AppSpacing.md),
          WaterIntakeLogForm(
            clientId: widget.clientId,
            selectedDate: _selectedDate,
            amountController: _amountController,
            onLogged: () {
              ref.invalidate(
                waterIntakeDayProvider((
                  clientId: widget.clientId,
                  date: _selectedDate,
                )),
              );
              _amountController.clear();
            },
          ),
          const SizedBox(height: AppSpacing.md),
          WaterIntakeEntriesList(
            clientId: widget.clientId,
            date: _selectedDate,
          ),
        ],
      ),
    );
  }
}

class WaterIntakeGoalCard extends ConsumerWidget {
  const WaterIntakeGoalCard({
    required this.clientId,
    required this.date,
    super.key,
  });

  final String clientId;
  final String date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final state = ref.watch(
      waterIntakeDayProvider((clientId: clientId, date: date)),
    );
    return state.when(
      loading: () => const FitLoadingState(label: 'Loading water intake…'),
      error: (error, _) => FitErrorState(
        icon: Icons.water_drop_outlined,
        title: 'Could not load water intake',
        message: 'Check your connection and try again.',
        onRetry: () => ref.invalidate(
          waterIntakeDayProvider((clientId: clientId, date: date)),
        ),
      ),
      data: (day) => FitCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            Row(
              spacing: AppSpacing.md,
              children: [
                const IconBadge(icon: Icons.water_drop_outlined),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Daily water target',
                        style: theme.textTheme.titleMedium,
                      ),
                      Text('${day.targetMl ~/ 1000} L per day', style: muted),
                    ],
                  ),
                ),
              ],
            ),
            Semantics(
              liveRegion: true,
              child: Text(
                '${day.totalMl} ml of ${day.targetMl} ml',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            LinearProgressIndicator(
              value: day.progress.clamp(0.0, 1.0),
              minHeight: 8,
            ),
            Text(
              day.totalMl >= day.targetMl
                  ? 'Target reached'
                  : '${day.remaining} ml remaining',
              style: muted,
            ),
            Text(
              '${day.entries.length} ${day.entries.length == 1 ? 'entry' : 'entries'} today',
              style: muted,
            ),
          ],
        ),
      ),
    );
  }
}

class WaterIntakeLogForm extends ConsumerStatefulWidget {
  const WaterIntakeLogForm({
    required this.clientId,
    required this.selectedDate,
    required this.amountController,
    required this.onLogged,
    super.key,
  });

  final String clientId;
  final String selectedDate;
  final TextEditingController amountController;
  final VoidCallback onLogged;

  @override
  ConsumerState<WaterIntakeLogForm> createState() => _WaterIntakeLogFormState();
}

class _WaterIntakeLogFormState extends ConsumerState<WaterIntakeLogForm> {
  bool _saving = false;

  Future<void> _add() async {
    final amount = int.tryParse(widget.amountController.text);
    final messenger = ScaffoldMessenger.of(context);
    if (amount == null || amount < 1 || amount > maxWaterEntryMl) {
      messenger.showMessage(
        'Enter a valid amount between 1 and 10,000 ml.',
        tone: FitTone.warning,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(logWaterIntakeProvider)(
        clientId: widget.clientId,
        date: widget.selectedDate,
        amountMl: amount,
      );
      if (mounted) widget.onLogged();
    } catch (error) {
      if (!mounted) return;
      messenger.showMessage(
        friendlyErrorMessage(error, action: 'log water intake'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          Text('Log water', style: theme.textTheme.titleMedium),
          TextField(
            controller: widget.amountController,
            decoration: const InputDecoration(
              labelText: 'Amount (ml)',
              hintText: '250',
              suffixText: 'ml',
            ),
            keyboardType: TextInputType.number,
          ),
          FilledButton(
            onPressed: _saving ? null : _add,
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}

class WaterIntakeEntriesList extends ConsumerWidget {
  const WaterIntakeEntriesList({
    required this.clientId,
    required this.date,
    super.key,
  });

  final String clientId;
  final String date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(
      waterIntakeDayProvider((clientId: clientId, date: date)),
    );
    return state.when(
      // The goal card above already shows that the day is loading or why it
      // could not be loaded, with its Try again button.
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (day) {
        if (day.entries.isEmpty) {
          return const FitEmptyState(
            icon: Icons.water_drop_outlined,
            title: 'No water logged yet',
            message: 'Add your first entry above.',
          );
        }
        return FitSettingsGroup(
          title: 'Logged today',
          children: [
            for (final entry in day.entries)
              ListTile(
                leading: const Icon(Icons.water_drop_outlined),
                title: Text('${entry.amountMl} ml'),
                subtitle: Text(
                  '${TimeOfDay.fromDateTime(entry.recordedAt).format(context)} '
                  '· ${entry.date}',
                ),
              ),
          ],
        );
      },
    );
  }
}
