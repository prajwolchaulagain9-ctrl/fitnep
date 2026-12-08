import 'package:flutter/material.dart';

import '../../../model/client/published_diet_plan.dart';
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

  final PublishedDietPlan plan;

  @override
  State<ClientPlanCard> createState() => _ClientPlanCardState();
}

class _ClientPlanCardState extends State<ClientPlanCard> {
  _PlanTab _tab = _PlanTab.overview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = widget.plan;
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
                    Text(plan.title, style: theme.textTheme.titleMedium),
                    Text(
                      'Version ${plan.version} • Published',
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

  final PublishedDietPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = plan.description;
    final dayCount = plan.dayCount;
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
  const _Meals({required this.plan});

  final PublishedDietPlan plan;

  @override
  Widget build(BuildContext context) {
    final empty = plan.portions.isEmpty && plan.dayCount == 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (plan.portions.isNotEmpty) DietPlanPortions(foods: plan.portions),
        if (plan.catalogueDays.isNotEmpty)
          DietPlanDaysView(days: plan.catalogueDays),
        if (plan.structuredDays.isNotEmpty)
          ExpansionTile(
            title: const Text('15-day meal schedule'),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: true,
            children: [
              DietPlanSchedule(
                days: plan.structuredDays,
                showAcknowledgements: false,
              ),
            ],
          ),
        if (plan.legacyDays.isNotEmpty)
          ExpansionTile(
            title: const Text('Meal schedule'),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: true,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final day in plan.legacyDays.entries)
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
