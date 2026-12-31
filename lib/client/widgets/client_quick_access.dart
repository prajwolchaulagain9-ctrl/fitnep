import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// The four Quick Access categories, always shown in this order on Home.
/// Each opens a real page: an existing feature, or a page that explains why
/// the feature is not available yet.
enum ClientQuickAccess {
  wellnessEssentials(
    'Wellness Essentials',
    'FitNep wellness products',
    Icons.spa_outlined,
    FitTopic.wellness,
    AppRoutes.clientWellnessEssentials,
    status: 'Coming soon',
    statusIcon: Icons.schedule_rounded,
  ),

  /// Locked for every client: there is no approval workflow yet, so no
  /// client is granted access by default (see PROJECT_CONTEXT.md).
  workoutRoutine(
    'Workout Routine',
    'Personalised by your dietitian',
    Icons.fitness_center_rounded,
    FitTopic.workout,
    AppRoutes.clientWorkoutRoutine,
    status: 'Locked',
    statusIcon: Icons.lock_outline_rounded,
  ),

  /// Success stories that FitNep clients chose to share. Explore is no
  /// longer a tab, so this card is its only entry point.
  explore(
    'Explore',
    'Client stories and results',
    Icons.auto_awesome_outlined,
    FitTopic.explore,
    AppRoutes.clientExplore,
  ),

  /// The existing BMI and weight history page.
  progress(
    'Progress',
    'Your BMI and weight history',
    Icons.insights_rounded,
    FitTopic.progress,
    AppRoutes.clientWellness,
  );

  const ClientQuickAccess(
    this.title,
    this.description,
    this.icon,
    this.topic,
    this.path, {
    this.status,
    this.statusIcon,
  });

  final String title;
  final String description;
  final IconData icon;
  final FitTopic topic;

  /// The page the card opens.
  final String path;

  /// A short note for a category that is not open yet, such as "Locked".
  final String? status;
  final IconData? statusIcon;
}

/// All four Quick Access cards in one horizontally scrolling row on the
/// client Home. Cards keep a fixed width (wider with large
/// text) instead of shrinking to fit, so narrow screens show one or two
/// cards and part of the next; the client swipes for the rest. Vertical
/// drags still scroll the page.
class ClientQuickAccessCarousel extends StatelessWidget {
  const ClientQuickAccessCarousel({super.key});

  static const carouselKey = Key('client_quick_access_carousel');

  /// Card width at normal text size.
  static const cardWidth = 168.0;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    return SingleChildScrollView(
      key: carouselKey,
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            for (final item in ClientQuickAccess.values)
              SizedBox(
                width: cardWidth * scale,
                child: ClientQuickAccessCard(item: item),
              ),
          ],
        ),
      ),
    );
  }
}

/// One Quick Access card: icon, title, description and, for a category
/// that is not open yet, its status.
class ClientQuickAccessCard extends StatelessWidget {
  const ClientQuickAccessCard({required this.item, super.key});

  final ClientQuickAccess item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final status = item.status;
    return FitCard(
      key: ValueKey('client_quick_access_${item.name}'),
      padding: AppLayout.cardPadding,
      semanticLabel: [item.title, item.description, ?status].join('. '),
      onTap: () => context.push(item.path),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconBadge(icon: item.icon, topic: item.topic),
          const SizedBox(height: 12),
          Text(
            item.title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item.description,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const Spacer(),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              if (status != null) ...[
                Icon(item.statusIcon, size: AppSizes.iconSmall, color: muted),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    status,
                    style: theme.textTheme.labelMedium?.copyWith(color: muted),
                  ),
                ),
              ] else ...[
                const Spacer(),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: AppSizes.iconSmall,
                  color: theme.colorScheme.primary,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
