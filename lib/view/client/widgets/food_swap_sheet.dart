import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/account.dart';
import '../../../model/client/client_meals.dart';
import '../../../model/nutrition/food_restriction_reason.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/client/food_swap.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import 'food_restriction_feedback.dart';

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
  Object? confirmationError;
  bool refreshMealOnRetry = false;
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
    final choice = selected;
    if (saving || choice == null) return;
    setState(() => saving = true);
    try {
      await request(choice.token);
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isCurrent == true) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showMessage(
          '${choice.serving.name} saved for ${widget.target.meal.name}.',
          tone: FitTone.success,
        );
      } else if (route?.isActive == true) {
        saving = false;
        reload(preview);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          saving = false;
          selected = null;
          confirmationError = error;
          preview = Future.value();
        });
      }
    }
  }

  Future<SwapPreview?> reloadMeal() async {
    final target = widget.target;
    final schedule = await ref.refresh(
      clientDailyMealsProvider(target.clientId).future,
    );
    if (!mounted || ModalRoute.of(context)?.isActive != true) return null;
    refreshMealOnRetry = false;
    final day = schedule.day;
    // Meal keys and food positions are only stable within one published version.
    if (day == null ||
        day.date != target.day.date ||
        day.planId != target.day.planId ||
        day.version != target.day.version ||
        !day.meals.any(
          (meal) =>
              meal.key == target.meal.key && meal.foods.length > target.index,
        )) {
      return null;
    }
    return request();
  }

  void reload(Future<SwapPreview?> shownPreview, {bool refreshMeal = false}) {
    if (saving || !identical(shownPreview, preview)) return;
    setState(() {
      selected = null;
      query = '';
      confirmationError = null;
      refreshMealOnRetry = refreshMeal;
      preview = refreshMeal ? reloadMeal() : request();
    });
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.target;
    final food = target.meal.foods[target.index];
    final theme = Theme.of(context);
    final choice = selected;
    final shownPreview = preview;
    return FutureBuilder<SwapPreview?>(
      future: shownPreview,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final loaded = snapshot.connectionState == ConnectionState.done;
        final error = confirmationError ?? (loaded ? snapshot.error : null);
        final rejection = swapRestrictionRejection(confirmationError);
        final matches =
            data?.options
                .where((o) => o.serving.name.toLowerCase().contains(query))
                .toList() ??
            [];
        return FitSheetBody(
          title: choice == null ? 'Swap food' : 'Review swap',
          trailing: saving ? null : const CloseButton(),
          footer: choice == null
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
            if (confirmationError == null && !loaded)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading swap options',
              )
            else if (rejection != null)
              Semantics(
                liveRegion: true,
                child: FitEmptyState(
                  icon: rejection == FoodRestrictionReason.conflict
                      ? Icons.shield_outlined
                      : Icons.info_outline_rounded,
                  title: switch (rejection) {
                    FoodRestrictionReason.conflict =>
                      'This alternative is no longer suitable',
                    FoodRestrictionReason.informationRequired =>
                      'Unable to verify this alternative',
                  },
                  message: switch (rejection) {
                    FoodRestrictionReason.conflict => 'This food conflicts with your current allergies or dietary restrictions. Please choose another alternative.',
                    FoodRestrictionReason.informationRequired => 'We couldn’t confirm that this food meets your current dietary requirements.',
                  },
                  action: FilledButton(
                    onPressed: () => reload(shownPreview),
                    child: const Text('Refresh alternatives'),
                  ),
                ),
              )
            else if (isSwapUnavailable(error))
              Semantics(
                liveRegion: true,
                child: FitEmptyState(
                  icon: Icons.info_outline_rounded,
                  title: 'This swap is no longer available',
                  message: 'Your meal or available alternatives may have changed. Refresh to see the latest options.',
                  action: FilledButton(
                    onPressed: () => reload(shownPreview, refreshMeal: true),
                    child: const Text('Refresh'),
                  ),
                ),
              )
            else if (error != null) ...[
              FitNotice(
                message: switch (error) {
                  AuthorizationFailure(:final message) => message,
                  _ => 'We couldn’t verify this swap. Check your connection and reload the options.',
                },
              ),
              TextButton(
                onPressed: () =>
                    reload(shownPreview, refreshMeal: refreshMealOnRetry),
                child: Text(
                  refreshMealOnRetry ? 'Refresh meals' : 'Reload options',
                ),
              ),
            ] else if (data == null)
              Semantics(
                liveRegion: true,
                child: const FitEmptyState(
                  icon: Icons.info_outline_rounded,
                  title: 'Your meal has changed',
                  message: 'Close this sheet and choose a food from your updated meals.',
                ),
              )
            else if (data.emptyReason case final reason?)
              FoodRestrictionEmptyState(reason)
            else if (data.options.isEmpty) ...[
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
                  const Text('No matches. Try another food name.')
                else if (data.restrictionsChecked)
                  const FoodRestrictionsChecked(),
                for (final option in matches) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _ServingRow(
                    option.serving,
                    onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      setState(() => selected = option);
                    },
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
