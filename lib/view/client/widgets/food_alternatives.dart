import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import 'food_restriction_feedback.dart';

class FoodAlternativesButton extends StatelessWidget {
  const FoodAlternativesButton(
    this.name,
    this.portion, {
    this.foodId,
    super.key,
  });

  final String name;
  final String? portion;
  final String? foodId;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      icon: const Icon(Icons.swap_horiz_rounded),
      label: const Text('Find alternatives'),
      onPressed: () => showFitSheet<void>(
        context,
        builder: (_) => _AlternativesSheet(name, portion, foodId),
      ),
    ),
  );
}

class _AlternativesSheet extends ConsumerStatefulWidget {
  const _AlternativesSheet(this.name, this.portion, this.foodId);
  final String name;
  final String? portion;
  final String? foodId;

  @override
  ConsumerState<_AlternativesSheet> createState() => _AlternativesSheetState();
}

class _AlternativesSheetState extends ConsumerState<_AlternativesSheet> {
  late Future<FoodAlternatives> results = load();
  String query = '';

  Future<FoodAlternatives> load() => ref
      .read(foodCatalogueRepositoryProvider)
      .alternatives(widget.name, widget.portion, foodId: widget.foodId);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final request = results;
    return FutureBuilder<FoodAlternatives>(
      future: request,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final matches =
            data?.foods
                .where((entry) => entry.search.contains(query))
                .toList() ??
            [];
        return FitSheetBody(
          title: 'Alternatives for ${widget.name}',
          trailing: const CloseButton(),
          children: [
            if (widget.portion case final portion?)
              Text('Planned serving · $portion'),
            const SizedBox(height: 16),
            if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading alternatives',
              )
            else if (data?.emptyReason case final reason?)
              FoodRestrictionEmptyState(reason)
            else if (data == null || data.foods.isEmpty) ...[
              if (data == null)
                FitInlineError(
                  message: switch (snapshot.error) {
                    AuthorizationFailure(:final message) => message,
                    _ => 'Unable to load alternatives. Please try again.',
                  },
                  onRetry: () {
                    if (!identical(results, request)) return;
                    setState(() {
                      results = load();
                    });
                  },
                )
              else
                const Text('No suitable alternative found.'),
              const SizedBox(height: 8),
              Text(
                'Tell Staff Support that ${widget.name} is unavailable and ask them to forward your concern to your assigned dietitian.',
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.chat_outlined),
                label: const Text('Open Staff Support'),
                onPressed: () {
                  final router = GoRouter.of(context);
                  Navigator.pop(context);
                  router.push(AppRoutes.clientStaffSupport);
                },
              ),
            ] else ...[
              Text(data.group, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Search alternatives',
                ),
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 16),
              if (matches.isEmpty)
                const Text('No matches. Try another food name.')
              else if (data.restrictionsChecked) ...[
                const FoodRestrictionsChecked(),
                const SizedBox(height: AppSpacing.sm),
              ],
              for (final entry in matches) ...[
                _Serving(entry.item, entry.grams),
                const Divider(height: 28),
              ],
              Text(
                'Nutrition per suggested serving · Nepal Food Composition Table and USDA FoodData Central',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Serving extends StatelessWidget {
  const _Serving(this.food, this.grams);
  final FoodCatalogueItem food;
  final int grams;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = grams / food.standardPortionSize;
    String amount(double? value) => (value! * scale).toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xs,
      children: [
        Text(food.name, style: theme.textTheme.titleSmall),
        Text(
          'Suggested serving · $grams g · ${(food.caloriesKcal! * scale).round()} kcal',
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        Wrap(
          spacing: AppSpacing.md,
          children: [
            Text('Protein ${amount(food.proteinGrams)} g'),
            Text('Carbs ${amount(food.carbohydrateGrams)} g'),
            Text('Fat ${amount(food.fatGrams)} g'),
          ],
        ),
      ],
    );
  }
}
