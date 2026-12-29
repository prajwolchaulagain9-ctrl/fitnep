import 'package:flutter/material.dart';

import '../../../model/client/published_diet_plan.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/widgets/diet_plan_nutrition_summary.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import '../../shared/formats.dart';
import 'diet_plan_meal_widgets.dart';
import '../../client/widgets/food_alternatives.dart';

/// Shown above a client's published plans.
class PlanReadyHero extends StatelessWidget {
  const PlanReadyHero({super.key});

  @override
  Widget build(BuildContext context) => const SuccessHero(
    key: Key('client_plan_ready'),
    icon: Icons.restaurant_menu_rounded,
    title: 'Your meal plan is ready',
    message: 'Open Meals to view your plan day by day.',
  );
}

enum _PlanTab {
  overview('Overview'),
  meals('Meals'),
  tips('Tips');

  const _PlanTab(this.label);

  final String label;
}

/// A published diet plan as the client sees it: read-only, split into
/// Overview, Meals and Tips. Staff and dietitians keep the full plan card.
class ClientPlanCard extends StatefulWidget {
  const ClientPlanCard({required this.plan, super.key});

  final PublishedDietPlan plan;

  @override
  State<ClientPlanCard> createState() => _ClientPlanCardState();
}

class _ClientPlanCardState extends State<ClientPlanCard> {
  _PlanTab _tab = _PlanTab.overview;
  int? _selectedDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = widget.plan;
    final tab = _tab;
    final published = plan.publishedAt;
    final publicationLabel = published == null
        ? 'Published'
        : 'Published ${formatDate(published.toLocal())}';
    return FitCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.restaurant_menu_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(plan.title, style: theme.textTheme.titleMedium),
                    Text(
                      'Version ${plan.version} • $publicationLabel',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Pill tabs wrap onto a second line at narrow widths and large
          // text, so every section stays reachable without sideways scrolling.
          FitChoiceChips(
            label: 'Plan section',
            options: _PlanTab.values,
            selected: tab,
            labelOf: (option) => option.label,
            keyOf: (option) => ValueKey('client_plan_tab_${option.name}'),
            onSelected: (option) => setState(() => _tab = option),
          ),
          const SizedBox(height: 12),
          switch (tab) {
            _PlanTab.overview => _Overview(plan: plan),
            _PlanTab.meals => _Meals(
              plan: plan,
              selectedDay: _selectedDay,
              onSelectDay: (day) => setState(() => _selectedDay = day),
            ),
            _PlanTab.tips => const _Tips(),
          },
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.plan});

  final PublishedDietPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = plan.description;
    final dayCount = plan.scheduleDays.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (description.isNotEmpty) Text(description),
        if (dayCount > 0)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusChip(
              icon: Icons.calendar_month_outlined,
              tone: FitTone.info,
              label: dayCount == 1 ? '1 day planned' : '$dayCount days planned',
            ),
          ),
        if (plan.foodNames.isNotEmpty)
          Text('Foods: ${plan.foodNames.join(', ')}'),
        if (description.isEmpty && dayCount == 0)
          Text(
            'Open the Meals tab to see your plan.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _Meals extends StatelessWidget {
  const _Meals({
    required this.plan,
    required this.selectedDay,
    required this.onSelectDay,
  });

  final PublishedDietPlan plan;
  final int? selectedDay;
  final ValueChanged<int?> onSelectDay;

  @override
  Widget build(BuildContext context) {
    final days = plan.scheduleDays;
    final day = days.contains(selectedDay) ? selectedDay : days.firstOrNull;
    final nutrition = day == null ? null : plan.nutritionForDay(day);
    final catalogueMeals =
        day != null && day > 0 && day <= plan.catalogueDays.length
        ? plan.catalogueDays[day - 1].meals
        : const [];
    final structuredMeals =
        plan.structuredDays
            .where((entry) => entry.number == day)
            .firstOrNull
            ?.meals ??
        const [];
    final legacyMeals = plan.legacyDays[day];
    final scheduledPortions = [
      for (final food in plan.portions)
        if (food.slot case final slot? when slot.day == day) food,
    ];
    final generalPortions = plan.portions
        .where((food) => food.slot == null)
        .toList();
    final hasMeals =
        catalogueMeals.isNotEmpty ||
        structuredMeals.isNotEmpty ||
        legacyMeals != null ||
        scheduledPortions.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (day != null && nutrition != null) ...[
          InputDecorator(
            decoration: const InputDecoration(labelText: 'Plan day'),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                key: const Key('client_plan_day_selector'),
                isExpanded: true,
                isDense: true,
                value: day,
                items: [
                  for (final option in days)
                    DropdownMenuItem(value: option, child: Text('Day $option')),
                ],
                onChanged: onSelectDay,
              ),
            ),
          ),
          if (hasMeals)
            DietPlanNutritionSummary(
              title: 'Daily nutrition',
              total: nutrition.total,
              isDaily: true,
              announceChanges: true,
            ),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            child: Column(
              key: ValueKey(day),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final (index, meal) in catalogueMeals.indexed)
                  DietPlanMealView(
                    meal: meal,
                    foodAction: FoodAlternativesButton.new,
                    nutrition: nutrition.meals[index].total,
                  ),
                for (final (index, meal) in structuredMeals.indexed)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      DietPlanNutritionSummary(
                        title: meal.type.label,
                        total: nutrition.meals[index].total,
                      ),
                      DietPlanMealDetails(
                        meal: meal,
                        foodAction: FoodAlternativesButton.new,
                      ),
                    ],
                  ),
                if (scheduledPortions.isNotEmpty)
                  DietPlanPortions(
                    foods: scheduledPortions,
                    foodAction: FoodAlternativesButton.new,
                    showHeader: false,
                    showDailyNutrition: false,
                  ),
                if (legacyMeals != null) Text(legacyMeals),
                if (!hasMeals) const Text('No meals planned for this day.'),
              ],
            ),
          ),
        ],
        if (generalPortions.isNotEmpty)
          DietPlanPortions(
            foods: generalPortions,
            foodAction: FoodAlternativesButton.new,
          ),
        if (day == null && generalPortions.isEmpty)
          const Text('No meals have been added to this plan.'),
      ],
    );
  }
}

class _Tips extends StatelessWidget {
  const _Tips();

  static const _tips = [
    (
      Icons.scale_outlined,
      'Follow the portions listed for each meal as closely as you can.',
    ),
    (
      Icons.swap_horiz_rounded,
      'Use Find alternatives when a food is unavailable. Staff Support can '
          'ask your dietitian for help.',
    ),
    (
      Icons.update_rounded,
      'New published versions appear here when they’re ready.',
    ),
    (
      Icons.event_note_outlined,
      'Bring questions about your plan to your next consultation.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      for (final (icon, text) in _tips)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(icon: icon, size: AppSizes.badgeSmall),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
    ],
  );
}
