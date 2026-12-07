import 'package:flutter/material.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_meals.dart';
import '../../../model/nutrition/diet_plan_day.dart' as named;
import '../../../model/nutrition/diet_plan_food.dart' as nutrition;
import '../../../widgets/ui/fitnep_ui.dart';
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import 'diet_plan_meals.dart';

/// Shown above a client's published plans.
class PlanReadyHero extends StatelessWidget {
  const PlanReadyHero({super.key});

  @override
  Widget build(BuildContext context) => const SuccessHero(
    key: Key('client_plan_ready'),
    icon: Icons.restaurant_menu_rounded,
    title: 'Your meal plan is ready',
    message:
        'Your dietitian has published your plan. Open the Meals tab to see '
        'what to eat each day.',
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

  final Map<String, dynamic> plan;

  @override
  State<ClientPlanCard> createState() => _ClientPlanCardState();
}

class _ClientPlanCardState extends State<ClientPlanCard> {
  _PlanTab _tab = _PlanTab.overview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = widget.plan;
    final status = AssignedClientPlanStatus.fromApi(
      plan['status'] ?? 'published',
    );
    final statusLabel = plan['publication_locked'] == true
        ? AssignedClientPlanStatus.locked.label
        : status.label;
    final tab = _tab;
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
                    Text(
                      plan['title'] as String? ?? 'Diet plan',
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      status == AssignedClientPlanStatus.draft ||
                              status == AssignedClientPlanStatus.unavailable
                          ? statusLabel
                          : 'Version ${plan['version'] ?? 1} • $statusLabel',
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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in _PlanTab.values)
                ChoiceChip(
                  key: ValueKey('client_plan_tab_${option.name}'),
                  label: Text(option.label),
                  selected: option == tab,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _tab = option),
                ),
            ],
          ),
          const SizedBox(height: 12),
          switch (tab) {
            _PlanTab.overview => _Overview(plan: plan),
            _PlanTab.meals => _Meals(plan: plan),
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

  final Map<String, dynamic> plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = plan['description'] as String? ?? '';
    final dayCount = _dayCount(plan);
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
        if (plan['foods'] case final List foods when foods.isNotEmpty)
          Text('Foods: ${foods.map((food) => food['name']).join(', ')}'),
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

  static int _dayCount(Map<String, dynamic> plan) {
    if (named.DietPlanDay.isCatalogueDays(plan['days'])) {
      return named.DietPlanDay.readList(plan['days']).length;
    }
    if (plan['days'] != null) {
      final structured = DietPlanDay.fromJson(plan['days']);
      if (structured.isNotEmpty) return structured.length;
    }
    return dietPlanDaySummaries(plan).length;
  }
}

class _Meals extends StatelessWidget {
  const _Meals({required this.plan});

  final Map<String, dynamic> plan;

  @override
  Widget build(BuildContext context) {
    final portions = nutrition.DietPlanFood.readList(plan['food_items']);
    final hasCatalogueDays = named.DietPlanDay.isCatalogueDays(plan['days']);
    final structuredDays = plan['days'] == null || hasCatalogueDays
        ? const <DietPlanDay>[]
        : DietPlanDay.fromJson(plan['days']);
    final days = dietPlanDaySummaries(plan);
    final empty =
        portions.isEmpty &&
        !hasCatalogueDays &&
        structuredDays.isEmpty &&
        days.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (portions.isNotEmpty) DietPlanPortions(foods: portions),
        if (hasCatalogueDays)
          DietPlanDaysView(days: named.DietPlanDay.readList(plan['days'])),
        if (structuredDays.isNotEmpty)
          ExpansionTile(
            title: const Text('15-day meal schedule'),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: true,
            children: [
              DietPlanSchedule(
                days: structuredDays,
                showAcknowledgements: false,
              ),
            ],
          ),
        if (days.isNotEmpty)
          ExpansionTile(
            title: const Text('Meal schedule'),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: true,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final day in days.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Day ${day.key}'),
                  subtitle: Text(day.value),
                ),
            ],
          ),
        if (empty) const Text('No meals have been added to this plan.'),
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
      'If a food does not suit you, tell your dietitian instead of swapping '
          'it on your own.',
    ),
    (
      Icons.update_rounded,
      'Your dietitian may publish a new version of your plan. The latest '
          'version always appears here.',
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
            IconBadge(icon: icon, size: 32),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
    ],
  );
}
