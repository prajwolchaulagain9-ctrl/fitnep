import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../routes/app_routes.dart';

class FoodAlternativesButton extends StatelessWidget {
  const FoodAlternativesButton(this.name, this.portion, {super.key});

  final String name;
  final String? portion;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      icon: const Icon(Icons.swap_horiz_rounded),
      label: const Text('Find alternatives'),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _AlternativesSheet(name, portion),
      ),
    ),
  );
}

class _AlternativesSheet extends ConsumerStatefulWidget {
  const _AlternativesSheet(this.name, this.portion);
  final String name;
  final String? portion;

  @override
  ConsumerState<_AlternativesSheet> createState() => _AlternativesSheetState();
}

class _AlternativesSheetState extends ConsumerState<_AlternativesSheet> {
  late Future<FoodAlternatives> results = load();
  String query = '';

  Future<FoodAlternatives> load() => ref
      .read(foodCatalogueRepositoryProvider)
      .alternatives(widget.name, widget.portion);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: FractionallySizedBox(
          heightFactor: .85,
          child: FutureBuilder<FoodAlternatives>(
            future: results,
            builder: (context, snapshot) {
              final data = snapshot.data;
              final matches =
                  data?.foods
                      .where((entry) => entry.search.contains(query))
                      .toList() ??
                  [];
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  Text(
                    'Alternatives for ${widget.name}',
                    style: theme.textTheme.titleLarge,
                  ),
                  if (widget.portion case final portion?)
                    Text('Planned serving · $portion'),
                  const SizedBox(height: 16),
                  if (snapshot.connectionState != ConnectionState.done)
                    const LinearProgressIndicator()
                  else if (data == null || data.foods.isEmpty) ...[
                    Text(
                      data == null
                          ? 'Unable to check your food restrictions.'
                          : 'No suitable alternative found.',
                    ),
                    if (data == null)
                      TextButton(
                        onPressed: () => setState(() => results = load()),
                        child: const Text('Try again'),
                      ),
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
                      const Text('No matches. Try another food name.'),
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
          ),
        ),
      ),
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
      spacing: 6,
      children: [
        Text(food.name, style: theme.textTheme.titleSmall),
        Text(
          'Suggested serving · $grams g · ${(food.caloriesKcal! * scale).round()} kcal',
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        Wrap(
          spacing: 14,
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
