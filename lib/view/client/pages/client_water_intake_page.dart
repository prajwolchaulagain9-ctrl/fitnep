import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../viewmodel/client/water_intake.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';

const maxWaterEntryMl = 10000;

/// The client's daily water intake tracker. Clients log water amounts and see
/// progress toward the daily target.
class ClientWaterIntakePage extends ConsumerStatefulWidget {
  const ClientWaterIntakePage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientWaterIntakePage> createState() => _ClientWaterIntakePageState();
}

class _ClientWaterIntakePageState extends ConsumerState<ClientWaterIntakePage> {
  final _amountController = TextEditingController();
  String? _pickedDate;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String get _selectedDate => _pickedDate ??
      nepalWallClock(DateTime.now()).toIso8601String().substring(0, 10);

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Water intake',
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaterIntakeGoalCard(
            clientId: widget.clientId,
            date: _selectedDate,
          ),
          const SizedBox(height: 16),
          WaterIntakeLogForm(
            clientId: widget.clientId,
            selectedDate: _selectedDate,
            amountController: _amountController,
            onLogged: () {
              ref.invalidate(waterIntakeDayProvider(
                (clientId: widget.clientId, date: _selectedDate),
              ));
              _amountController.clear();
            },
          ),
          const SizedBox(height: 16),
          Expanded(
            child: WaterIntakeEntriesList(
              clientId: widget.clientId,
              date: _selectedDate,
            ),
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
    final state = ref.watch(waterIntakeDayProvider(
      (clientId: clientId, date: date),
    ));
    return state.when(
      loading: () => const FitLoadingState(label: 'Loading water intake…'),
      error: (error, _) => FitErrorState(
        icon: Icons.water_drop_outlined,
        title: 'Could not load water intake',
        message: 'Check your connection and try again.',
        onRetry: () => ref.invalidate(waterIntakeDayProvider(
          (clientId: clientId, date: date),
        )),
      ),
      data: (day) => FitCard(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.water_drop_outlined,
                    size: 32,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Daily water target',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${day.targetMl ~/ 1000} L per day',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  '${day.totalMl} ml of ${day.targetMl} ml',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              LinearProgressIndicator(
                value: day.progress.clamp(0.0, 1.0),
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
                valueColor: AlwaysStoppedAnimation<Color>(
                  day.totalMl >= day.targetMl
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.secondary,
                ),
              ),
              Text(
                day.totalMl >= day.targetMl
                    ? 'Target reached'
                    : '${day.remaining} ml remaining',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                '${day.entries.length} entry${day.entries.length == 1 ? '' : 's'} today',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WaterIntakeLogForm extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return FitCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              'Log water',
              style: theme.textTheme.titleMedium,
            ),
            TextField(
              controller: amountController,
              decoration: const InputDecoration(
                labelText: 'Amount (ml)',
                hintText: '250',
                border: OutlineInputBorder(),
                suffixText: 'ml',
              ),
              keyboardType: TextInputType.number,
            ),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      final amount = int.tryParse(amountController.text);
                      if (amount == null || amount < 1 || amount > maxWaterEntryMl) {
                        ScaffoldMessenger.of(context).hideCurrentSnackBar();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Enter a valid amount between 1 and 10,000 ml.',
                            ),
                          ),
                        );
                        return;
                      }
                      ref.read(logWaterIntakeProvider)(
                        clientId: clientId,
                        date: selectedDate,
                        amountMl: amount,
                      ).then((_) => onLogged());
                    },
                    child: const Text('Add'),
                  ),
                ),
              ],
            ),
          ],
        ),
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
    final state = ref.watch(waterIntakeDayProvider(
      (clientId: clientId, date: date),
    ));
    return state.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(
        child: Text('Could not load entries.'),
      ),
      data: (day) {
        if (day.entries.isEmpty) {
          return const Center(
            child: Text('No water logged yet. Add your first entry above.'),
          );
        }
        return ListView.separated(
          itemCount: day.entries.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final entry = day.entries[index];
            final time = TimeOfDay.fromDateTime(entry.recordedAt);
            return ListTile(
              leading: const Icon(Icons.water_drop_outlined),
              title: Text('${entry.amountMl} ml'),
              subtitle: Text(
                '${time.format(context)} · ${entry.date}',
              ),
            );
          },
        );
      },
    );
  }
}
