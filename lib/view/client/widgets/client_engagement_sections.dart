import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/client/client_engagement.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/client/client_engagement.dart';
import '../../../viewmodel/client/water_intake.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';
import 'nepal_day_refresher.dart';

/// Badges, today's goals and the streak on the client Home, in that order.
/// Everything shown is the server's answer: while it loads or when it fails
/// there are no figures, except that a failed update keeps today's last ones
/// and says that they may be old.
class ClientEngagementSections extends ConsumerStatefulWidget {
  const ClientEngagementSections({required this.clientId, super.key});

  final String clientId;

  static const errorKey = Key('client_home_engagement_error');
  static const outdatedKey = Key('client_home_engagement_outdated');
  static Key badgeKey(AchievementBadge badge) =>
      Key('client_home_badge_${badge.id}');
  static const mealsGoalKey = Key('client_home_goal_meals');
  static const waterGoalKey = Key('client_home_goal_water');
  static const goalsProgressKey = Key('client_home_goals_progress');
  static const goalsStatusKey = Key('client_home_goals_status');
  static const streakKey = Key('client_home_streak');

  @override
  ConsumerState<ClientEngagementSections> createState() =>
      _ClientEngagementSectionsState();
}

class _ClientEngagementSectionsState
    extends ConsumerState<ClientEngagementSections>
    with AutomaticKeepAliveClientMixin {
  /// Scrolling down Home and back does not read the goals again.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(clientEngagementProvider(widget.clientId));
    // Figures from before an error are never shown, and yesterday's are not
    // shown while the new day loads.
    final engagement =
        state.hasError ||
            state.isLoading && state.value?.today != engagementDay(ref)
        ? null
        : state.value;
    void refresh() => refreshClientEngagement(ref, widget.clientId);
    return NepalDayRefresher(
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppSpacing.sm),
          if (state.hasError && !state.isLoading)
            FitCard(
              key: ClientEngagementSections.errorKey,
              child: FitInlineError(
                message: 'Your badges, goals and streak could not be loaded.',
                onRetry: refresh,
              ),
            )
          else if (engagement == null)
            const FitCard(child: Text('Loading your badges and goals…'))
          else ...[
            if (engagement.outdated) ...[
              FitNotice(
                key: ClientEngagementSections.outdatedKey,
                tone: FitTone.warning,
                icon: Icons.cloud_off_outlined,
                message:
                    'Not updated. Your badges, goals and streak may be out of '
                    'date.',
                action: TextButton(
                  onPressed: refresh,
                  child: const Text('Try again'),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            const SectionHeader(title: 'Achievement badges'),
            const SizedBox(height: AppSpacing.md),
            FitCardStrip(
              cardWidth: 124,
              children: [
                for (final progress in engagement.badges)
                  _BadgeCard(progress: progress),
              ],
            ),
            const SizedBox(height: AppSpacing.section),
            const SectionHeader(title: 'Today’s goals'),
            const SizedBox(height: AppSpacing.md),
            _GoalsCard(clientId: widget.clientId, engagement: engagement),
            const SizedBox(height: AppSpacing.section),
            const SectionHeader(title: 'Daily streak'),
            const SizedBox(height: AppSpacing.md),
            _StreakCard(engagement: engagement),
          ],
          const SizedBox(height: AppSpacing.lg),
        ],
      ),
    );
  }
}

class _BadgeCard extends StatelessWidget {
  const _BadgeCard({required this.progress});

  final BadgeProgress progress;

  static IconData _icon(AchievementBadge badge) => switch (badge) {
    AchievementBadge.hydrationHero => Icons.water_drop_rounded,
    AchievementBadge.mealChampion => Icons.restaurant_rounded,
    AchievementBadge.consistencyStar => Icons.star_rounded,
    AchievementBadge.comebackChampion => Icons.replay_rounded,
    AchievementBadge.workoutWarrior => Icons.fitness_center_rounded,
  };

  static FitTone _tone(AchievementBadge badge) => switch (badge) {
    AchievementBadge.hydrationHero => FitTone.info,
    AchievementBadge.mealChampion => FitTone.success,
    AchievementBadge.consistencyStar => FitTone.warning,
    AchievementBadge.comebackChampion => FitTone.review,
    AchievementBadge.workoutWarrior => FitTone.neutral,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (:badge, :available, :earned, :earnedOn) = progress;
    final status = earned
        ? 'Earned'
        : available
        ? 'Not earned yet'
        : 'Coming later';
    final date = earnedOn == null
        ? null
        : formatDate(DateTime.parse('${earnedOn}T00:00:00Z'));
    return FitCard(
      key: ClientEngagementSections.badgeKey(badge),
      padding: AppLayout.panelPadding,
      semanticLabel: '${badge.title}, $status',
      onTap: () => explainInDialog(
        context,
        title: badge.title,
        message: [
          badge.rule,
          if (earned && date != null) 'You earned it on $date.',
        ].join('\n\n'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xs,
        children: [
          IconBadge(
            icon: earned ? _icon(badge) : Icons.lock_outline_rounded,
            tone: earned ? _tone(badge) : FitTone.neutral,
            size: AppSizes.badgeSmall,
          ),
          Text(badge.title, style: theme.textTheme.titleSmall),
          Text(
            status,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Today's progress and the goals that apply. The percentage and the meal
/// counts are the server's; the water is the shared tracker's, the same as in
/// the Health overview.
class _GoalsCard extends ConsumerWidget {
  const _GoalsCard({required this.clientId, required this.engagement});

  final String clientId;
  final ClientEngagement engagement;

  /// Reads the goals again when the tracker learned something they do not
  /// include yet, like water added on another phone, or lost access.
  void _followWater(WidgetRef ref, AsyncValue<WaterTrackerState> water) {
    final goals = ref.read(clientEngagementProvider(clientId));
    final counted = goals.value;
    if (counted == null || goals.hasError || water.isLoading) return;
    final error = water.error;
    final today = water.value?.today;
    final differs = water.hasError
        ? error is AuthorizationRequestFailure && error.isAccessDenied
        : today != null &&
              !water.value!.busy &&
              (today.date, today.totalMl, today.targetMl) !=
                  (counted.today, counted.waterMl, counted.waterTargetMl);
    if (differs) refreshClientEngagement(ref, clientId);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final provider = waterTrackerProvider(clientId);
    ref.listen(provider, (_, next) => _followWater(ref, next));
    final state = ref.watch(provider);
    // After an error, or from another day, amounts are never shown.
    final loaded = state.hasError ? null : state.value;
    final water = loaded?.today.date == engagement.today ? loaded : null;
    final waterFailed =
        water == null &&
        !state.isLoading &&
        (state.hasError || (loaded?.outdated ?? false));
    final percent = engagement.overallPercent;
    final status = engagement.goalsStatus(
      water == null
          ? null
          : (totalMl: water.shownTotalMl, targetMl: water.today.targetMl),
    );
    return FitCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Semantics(
              container: true,
              label: [
                'Today’s goals: $percent% done',
                ?status?.label,
              ].join('. '),
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.xs,
                    children: [
                      Text(
                        '$percent% done today',
                        style: theme.textTheme.titleMedium,
                      ),
                      if (status != null)
                        StatusChip(
                          key: ClientEngagementSections.goalsStatusKey,
                          label: status.label,
                          tone: todayGoalsStatusTone(status),
                        ),
                    ],
                  ),
                  LinearProgressIndicator(
                    key: ClientEngagementSections.goalsProgressKey,
                    value: percent / 100,
                    minHeight: 6,
                  ),
                ],
              ),
            ),
          ),
          FitSettingsTile(
            key: ClientEngagementSections.mealsGoalKey,
            icon: Icons.restaurant_menu_rounded,
            tone: FitTone.success,
            title: 'Meal updates',
            subtitle: engagement.hasMeals
                ? '${engagement.recordedMeals} of ${engagement.plannedMeals} '
                      'meals recorded'
                : 'No meals planned today',
            onTap: () => context.push(AppRoutes.clientMeals),
          ),
          FitSettingsTile(
            key: ClientEngagementSections.waterGoalKey,
            icon: Icons.water_drop_outlined,
            tone: FitTone.info,
            title: 'Water intake',
            subtitle: water == null
                ? (waterFailed
                      ? 'Could not load. Tap to try again.'
                      : 'Loading')
                : [
                    '${formatWater(water.shownTotalMl)} of '
                        '${formatWater(water.today.targetMl)}'
                        '${water.today.hasDietitianTarget ? '' : ' (default target)'}',
                    if (water.unsaved != null) 'One amount is not saved yet',
                    if (water.outdated) 'May be out of date',
                  ].join('. '),
            onTap: waterFailed
                ? () => unawaited(ref.read(provider.notifier).refresh())
                : () => context.push(AppRoutes.clientWaterIntake),
          ),
        ],
      ),
    );
  }
}

class _StreakCard extends StatelessWidget {
  const _StreakCard({required this.engagement});

  final ClientEngagement engagement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = engagement.streakDays;
    final trackedToday = engagement.week.last.tracked;
    final needed = engagement.hasMeals
        ? 'Record today’s meals and some water'
        : 'Add some water today';
    return FitCard(
      key: ClientEngagementSections.streakKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          Row(
            spacing: AppSpacing.md,
            children: [
              IconBadge(
                icon: Icons.local_fire_department_rounded,
                tone: days > 0 ? FitTone.warning : FitTone.neutral,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      days == 1 ? '1 day' : '$days days',
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(
                      trackedToday
                          ? 'Today is tracked. Well done!'
                          : days > 0
                          ? '$needed to keep your streak.'
                          : '$needed to start a streak.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            children: [
              for (final day in engagement.week)
                Expanded(child: _StreakDot(day: day)),
            ],
          ),
        ],
      ),
    );
  }
}

class _StreakDot extends StatelessWidget {
  const _StreakDot({required this.day});

  final StreakDay day;

  static const double _size = 28;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = fitToneColors(
      context,
      day.tracked ? FitTone.success : FitTone.neutral,
    );
    final date = DateTime.parse('${day.date}T00:00:00Z');
    final state = day.tracked
        ? 'tracked'
        : day.today
        ? 'not tracked yet'
        : 'not tracked';
    return Semantics(
      container: true,
      label: '${day.today ? 'Today' : DateFormat.EEEE().format(date)}, $state',
      excludeSemantics: true,
      child: Column(
        spacing: AppSpacing.xxs,
        children: [
          Container(
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.background,
              border: day.today
                  ? Border.all(color: theme.colorScheme.primary, width: 2)
                  : null,
            ),
            child: day.tracked
                ? Icon(
                    Icons.check_rounded,
                    size: AppSizes.iconSmall,
                    color: colors.foreground,
                  )
                : null,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              DateFormat.E().format(date),
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}
