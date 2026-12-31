import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/client_meals.dart';
import '../../../viewmodel/client/food_swap.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class FoodSwapButton extends StatelessWidget {
  const FoodSwapButton({
    required this.clientId,
    required this.day,
    required this.meal,
    required this.index,
    super.key,
  });
  final String clientId;
  final ClientMealDay day;
  final ClientMeal meal;
  final int index;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      icon: const Icon(Icons.swap_horiz_rounded),
      label: const Text('Swap food'),
      onPressed: () =>
          showFitSheet<void>(context, builder: (_) => _SwapSheet(this)),
    ),
  );
}

class _SwapSheet extends ConsumerStatefulWidget {
  const _SwapSheet(this.target);
  final FoodSwapButton target;

  @override
  ConsumerState<_SwapSheet> createState() => _SwapSheetState();
}

class _SwapSheetState extends ConsumerState<_SwapSheet> {
  late Future<SwapPreview?> preview = request();
  SwapOption? selected;
  bool saving = false;
  bool failed = false;
  String query = '';

  Future<SwapPreview?> request([String? token]) {
    final target = widget.target;
    return ref.read(foodSwapProvider)(
      target.clientId,
      target.day,
      target.meal.key,
      target.index,
      token: token,
    );
  }

  Future<void> confirm() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await request(selected!.token);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showMessage(
          '${selected!.serving.name} saved for ${widget.target.meal.name}.',
          tone: FitTone.success,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          failed = true;
        });
      }
    }
  }

  void reload() => setState(() {
    selected = null;
    query = '';
    failed = false;
    preview = request();
  });

  @override
  Widget build(BuildContext context) {
    final target = widget.target;
    final food = target.meal.foods[target.index];
    final theme = Theme.of(context);
    final choice = selected;
    return FutureBuilder<SwapPreview?>(
      future: preview,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final matches =
            data?.options
                .where((o) => o.serving.name.toLowerCase().contains(query))
                .toList() ??
            [];
        return FitSheetBody(
          title: choice == null ? 'Swap food' : 'Review swap',
          trailing: saving ? null : const CloseButton(),
          footer: choice == null || failed
              ? null
              : FilledButton(
                  onPressed: saving ? null : confirm,
                  child: Text(saving ? 'Saving…' : 'Confirm swap'),
                ),
          children: [
            Text(
              '${target.meal.name}  ·  ${MaterialLocalizations.of(context).formatMediumDate(DateTime.parse(target.day.date))}',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator()
            else if (snapshot.hasError || failed) ...[
              const FitNotice(
                message: 'We couldn’t verify this swap. Check your connection and reload the options.',
              ),
              TextButton(
                onPressed: reload,
                child: const Text('Reload options'),
              ),
            ] else if (data == null || data.options.isEmpty) ...[
              Text(food.name, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'No approved swap with matching calories is available. Ask your dietitian about another serving.',
              ),
            ] else ...[
              _ServingRow(data.current!, label: 'Current serving'),
              const SizedBox(height: AppSpacing.md),
              if (choice != null) ...[
                _ServingRow(
                  choice.serving,
                  label: 'New serving',
                  highlighted: true,
                ),
                const SizedBox(height: AppSpacing.md),
                const Text(
                  'Only this meal will change. Your published plan stays the same.',
                ),
                TextButton(
                  onPressed: saving
                      ? null
                      : () => setState(() {
                          selected = null;
                          query = '';
                        }),
                  child: const Text('Choose another food'),
                ),
              ] else ...[
                Text(
                  'Approved by your dietitian',
                  style: theme.textTheme.titleMedium,
                ),
                if (data.options.length > 5)
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search approved foods',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (s) =>
                        setState(() => query = s.trim().toLowerCase()),
                  ),
                if (matches.isEmpty)
                  const Text('No matches. Try another food name.'),
                for (final option in matches) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _ServingRow(
                    option.serving,
                    onTap: () => setState(() => selected = option),
                  ),
                ],
              ],
            ],
          ],
        );
      },
    );
  }
}

class _ServingRow extends StatelessWidget {
  const _ServingRow(
    this.food, {
    this.label,
    this.highlighted = false,
    this.onTap,
  });
  final SwapServing food;
  final String? label;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      onTap: onTap,
      color: highlighted ? theme.colorScheme.primaryContainer : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                if (label != null)
                  Text(label!, style: theme.textTheme.labelMedium),
                Text(food.name, style: theme.textTheme.titleMedium),
                Wrap(
                  spacing: AppSpacing.md,
                  children: [
                    Text(food.portion, style: theme.textTheme.labelLarge),
                    Text(
                      '${food.calories.toStringAsFixed(1)} kcal',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (onTap != null) const Icon(Icons.chevron_right_rounded),
          if (highlighted) const Icon(Icons.check_circle_outline_rounded),
        ],
      ),
    );
  }
}
