import 'package:flutter/material.dart';

class ClientActivityCard extends StatelessWidget {
  const ClientActivityCard({
    super.key,
    required this.weight,
    required this.onOpenWeightHistory,
    required this.onOpenNutrition,
    required this.onOpenMeals,
  });

  final String? weight;
  final VoidCallback onOpenWeightHistory;
  final VoidCallback onOpenNutrition;
  final VoidCallback onOpenMeals;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const ClientDashboardSectionTitle('Today’s activity'),
          LayoutBuilder(
            builder: (context, constraints) {
              final tiles = [
                _ActivityTile(
                  icon: Icons.monitor_weight_outlined,
                  title: 'Weight',
                  value: weight ?? 'Not recorded at setup',
                  actionLabel: 'Weight history',
                  onTap: onOpenWeightHistory,
                ),
                _ActivityTile(
                  icon: Icons.restaurant_menu_rounded,
                  title: 'Diet plan',
                  value: 'View nutrition',
                  onTap: onOpenNutrition,
                ),
              ];
              if (constraints.maxWidth < 246 ||
                  MediaQuery.textScalerOf(context).scale(16) > 26) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: tiles,
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [for (final tile in tiles) Expanded(child: tile)],
                ),
              );
            },
          ),
          _ActivityPreview(
            icon: Icons.schedule_outlined,
            title: 'Meals',
            onTap: onOpenMeals,
          ),
          const _ActivityPreview(
            icon: Icons.directions_walk_outlined,
            title: 'Device activity',
            description: 'Steps, distance and active minutes coming soon.',
          ),
        ],
      ),
    ),
  );
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.actionLabel,
  });

  final IconData icon;
  final String title;
  final String value;
  final String? actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    return Material(
      color: colors.primaryContainer,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, size: 22, color: colors.primary),
                  Icon(
                    Icons.arrow_outward_rounded,
                    size: 17,
                    color: colors.primary,
                  ),
                ],
              ),
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
              Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
              if (actionLabel case final label?)
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityPreview extends StatelessWidget {
  const _ActivityPreview({
    required this.icon,
    required this.title,
    this.description,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final leading = Icon(icon, color: colors.primary, size: 21);
    final heading = Text(title, style: theme.textTheme.titleMedium);
    return Material(
      color: theme.brightness == Brightness.dark
          ? colors.surfaceContainer
          : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: onTap != null
          ? ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              minTileHeight: 48,
              leading: leading,
              title: heading,
              trailing: const Icon(Icons.chevron_right),
              onTap: onTap,
            )
          : Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  leading,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        heading,
                        if (description case final text?)
                          Text(text, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class ClientHydrationPreview extends StatelessWidget {
  const ClientHydrationPreview({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            const ClientDashboardSectionTitle('Water intake'),
            Text(
              'Daily water logging coming soon.',
              style: theme.textTheme.bodySmall,
            ),
            ExcludeSemantics(
              child: Row(
                spacing: 6,
                children: [
                  Icon(Icons.water_drop_outlined, color: colors.primary),
                  for (var i = 0; i < 8; i++)
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          border: Border.all(color: colors.outlineVariant),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const SizedBox(height: 24),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ClientNutritionTip extends StatelessWidget {
  const ClientNutritionTip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(
                  Icons.lightbulb_outline_rounded,
                  color: colors.onSecondaryContainer,
                ),
                Expanded(
                  child: ClientDashboardSectionTitle(
                    'Nutrition tip',
                    color: colors.onSecondaryContainer,
                  ),
                ),
              ],
            ),
            Text(
              'Use the portions in your diet plan when you prep meals for the day.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ClientDashboardSectionTitle extends StatelessWidget {
  const ClientDashboardSectionTitle(this.title, {this.color, super.key});

  final String title;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(color: color, fontWeight: FontWeight.w700),
    ),
  );
}
