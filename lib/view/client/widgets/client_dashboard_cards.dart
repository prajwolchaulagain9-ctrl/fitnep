import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/client_meals.dart';
import '../../../repo/authorization/published_diet_plan_cache.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../../widgets/empty_state_widget.dart';
import '../../../widgets/loading_message.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart';
import 'meal_photo_picker_button.dart';

class ClientActivityCard extends StatelessWidget {
  const ClientActivityCard({
    super.key,
    required this.clientId,
    required this.weight,
    required this.onOpenWeightHistory,
    required this.onOpenNutrition,
  });

  final String clientId;
  final String? weight;
  final VoidCallback onOpenWeightHistory;
  final VoidCallback onOpenNutrition;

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
          ClientDailyMealsCard(clientId: clientId),
          const _ActivityPreview(
            icon: Icons.directions_walk_outlined,
            title: 'Device activity',
            content: Text('Steps, distance and active minutes coming soon.'),
          ),
        ],
      ),
    ),
  );
}

class ClientDailyMealsCard extends StatelessWidget {
  const ClientDailyMealsCard({
    required this.clientId,
    this.onOpenMeals,
    super.key,
  });

  final String clientId;
  final VoidCallback? onOpenMeals;

  @override
  Widget build(BuildContext context) => _ActivityPreview(
    icon: Icons.schedule_outlined,
    title: 'Meals',
    onTap: onOpenMeals,
    content: ClientDailyMeals(clientId: clientId, isPreview: true),
  );
}

class ClientMealsShortcut extends StatelessWidget {
  const ClientMealsShortcut({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FitCard(
    padding: EdgeInsets.zero,
    child: ListTile(
      leading: const IconBadge(icon: Icons.schedule_outlined),
      title: const Text('Meals'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}

class ClientDailyMeals extends ConsumerStatefulWidget {
  const ClientDailyMeals({
    required this.clientId,
    this.isPreview = false,
    this.savedPlan,
    super.key,
  });

  final String clientId;
  final bool isPreview;
  final SavedPublishedDietPlan? savedPlan;

  @override
  ConsumerState<ClientDailyMeals> createState() => _ClientDailyMealsState();
}

class _ClientDailyMealsState extends ConsumerState<ClientDailyMeals> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.savedPlan == null &&
            (ModalRoute.isCurrentOf(context) ?? true)) {
          ref.invalidate(clientDailyMealsProvider(widget.clientId));
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clientId = widget.clientId;
    final provider = clientDailyMealsProvider(clientId);
    final selection = clientMealDateProvider(clientId);
    final selectedDate = ref.watch(selection);
    final savedPlan = widget.savedPlan;
    final schedule = savedPlan == null
        ? ref.watch(provider)
        : AsyncData(
            savedClientMealSchedule(
              plan: {...savedPlan.data, 'version': savedPlan.plan.version},
              publishedAt:
                  savedPlan.plan.publishedAt ?? savedPlan.plan.createdAt,
              dayCount: savedPlan.plan.scheduleDays.lastOrNull ?? 0,
              now: DateTime.now(),
              selectedDate: selectedDate,
            ),
          );
    final date = selectedDate ?? schedule.value?.date;
    final saved =
        !widget.isPreview &&
            canShowSavedPlan(schedule.asError?.error) &&
            schedule.value?.date == date
        ? schedule.value
        : null;
    final planDay = schedule.value?.date == date
        ? schedule.value?.planDay
        : null;
    final calendarDate = date == null
        ? null
        : DateTime.parse('${date}T00:00:00Z');

    final navigation = ref.read(selection.notifier);
    VoidCallback? step(int days) => navigation.canStep(schedule, days)
        ? () => navigation.step(
            savedPlan == null ? ref.read(provider) : schedule,
            days,
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (calendarDate != null)
          Row(
            children: [
              IconButton(
                tooltip: 'Previous day',
                onPressed: step(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    children: [
                      Text(
                        MaterialLocalizations.of(context)
                            .formatFullDate(calendarDate),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      if (planDay != null)
                        Text(
                          'Plan Day $planDay',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next day',
                onPressed: step(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        if (saved != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text('Offline · showing saved meals'),
              TextButton(
                onPressed: () => ref.invalidate(provider),
                child: const Text('Refresh meals'),
              ),
            ],
          ),
        (saved == null ? schedule : AsyncData(saved)).when(
          skipLoadingOnRefresh:
              schedule.hasValue && schedule.value?.date == date,
          loading: () => const LoadingMessage(message: 'Loading meals…'),
          error: (error, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Could not load meals.'),
              if (clientMealLoadHelp(error) case final message?) Text(message),
              TextButton(
                onPressed: () => ref.invalidate(provider),
                child: const Text('Try again'),
              ),
            ],
          ),
          data: (schedule) {
            if (schedule.startUnavailable) {
              return const Text('Your diet plan start date is unavailable.');
            }
            final date = schedule.date;
            final period = schedule.period;
            if (schedule.planNotStarted ||
                (date != null &&
                    period != null &&
                    date.compareTo(period.start) < 0)) {
              return const Text('Your diet plan has not started yet.');
            }
            if (date != null &&
                period != null &&
                date.compareTo(period.end) > 0) {
              return const Text('Your diet plan has ended.');
            }
            final day = schedule.day;
            if (day == null || day.meals.isEmpty) {
              return const EmptyStateWidget(
                icon: Icons.event_busy_outlined,
                title: 'No meals scheduled',
                subtitle: 'There are no meals assigned to you for this day.',
              );
            }
            final isToday = schedule.date == schedule.today;
            return _DailyMealContent(
              key: ValueKey((clientId, day.planId, day.version, day.date)),
              clientId: clientId,
              day: day,
              isPreview: widget.isPreview,
              showStatus: savedPlan == null,
              onSave: isToday && saved == null && savedPlan == null
                  ? (mealKey, status) => ref.read(saveClientMealStatusProvider)(
                      clientId,
                      day,
                      mealKey,
                      status,
                    )
                  : null,
            );
          },
        ),
      ],
    );
  }
}

class _DailyMealContent extends StatefulWidget {
  const _DailyMealContent({
    required this.clientId,
    required this.day,
    required this.isPreview,
    required this.showStatus,
    required this.onSave,
    super.key,
  });

  final String clientId;
  final ClientMealDay day;
  final bool isPreview;
  final bool showStatus;
  final Future<ClientMealSaveResult> Function(String, ClientMealStatus)? onSave;

  @override
  State<_DailyMealContent> createState() => _DailyMealContentState();
}

class _DailyMealContentState extends State<_DailyMealContent> {
  static const _previewMealCount = 4;

  final _confirmedStatuses = <String, ClientMealStatus>{};
  bool _showAllMeals = false;

  ClientMealStatus _statusFor(String mealKey) =>
      widget.day.statuses[mealKey] ??
      _confirmedStatuses[mealKey] ??
      ClientMealStatus.pending;

  @override
  Widget build(BuildContext context) {
    final meals = widget.day.meals;
    final save = widget.onSave;
    var logged = 0;
    var skipped = 0;
    for (final meal in meals) {
      final status = _statusFor(meal.key);
      if (status == ClientMealStatus.logged) logged++;
      if (status == ClientMealStatus.skipped) skipped++;
    }
    final total = meals.length;
    final canExpand = widget.isPreview && total > _previewMealCount;
    final visibleMeals = canExpand && !_showAllMeals
        ? meals.take(_previewMealCount)
        : meals;
    final completion = logged / total;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (widget.showStatus)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Semantics(
                header: true,
                child: Text('Daily Meal Progress', style: textTheme.titleSmall),
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Completion: ${(completion * 100).round()}%',
                  style: textTheme.labelLarge,
                ),
              ),
              LinearProgressIndicator(
                value: completion,
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
                semanticsLabel: 'Daily meal completion',
              ),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text('Total meals: $total'),
                  Text('Logged meals: $logged'),
                  Text('Skipped meals: $skipped'),
                  Text('Pending meals: ${total - logged - skipped}'),
                ],
              ),
            ],
          ),
        if (canExpand)
          TextButton(
            onPressed: () => setState(() => _showAllMeals = !_showAllMeals),
            child: Text(
              _showAllMeals ? 'Show fewer meals' : 'Show all $total meals',
            ),
          ),
        for (final meal in visibleMeals)
          _MealDetails(
            key: ValueKey(meal.key),
            meal: meal,
            showStatus: widget.showStatus,
            photoPicker: widget.isPreview
                ? null
                : MealPhotoPickerButton(
                    clientId: widget.clientId,
                    mealName: meal.name,
                    meal: (
                      planId: widget.day.planId,
                      planVersion: widget.day.version,
                      scheduledDate: widget.day.date,
                      mealKey: meal.key,
                    ),
                  ),
            readStatus: () => _statusFor(meal.key),
            onSave: save == null
                ? null
                : (status) async {
                    final saved = await save(meal.key, status);
                    if (mounted) {
                      setState(
                        () => _confirmedStatuses[meal.key] = saved.status,
                      );
                    }
                    return saved;
                  },
          ),
      ],
    );
  }
}

class _MealDetails extends StatefulWidget {
  const _MealDetails({
    required this.meal,
    required this.photoPicker,
    required this.showStatus,
    required this.readStatus,
    required this.onSave,
    super.key,
  });

  final ClientMeal meal;
  final MealPhotoPickerButton? photoPicker;
  final bool showStatus;
  final ClientMealStatus Function() readStatus;
  final Future<ClientMealSaveResult> Function(ClientMealStatus)? onSave;

  @override
  State<_MealDetails> createState() => _MealDetailsState();
}

class _MealDetailsState extends State<_MealDetails> {
  bool _confirmingSkip = false;
  bool _saving = false;
  bool _saveFailed = false;
  bool _alreadyRecorded = false;

  ClientMealStatus get _status => widget.readStatus();

  Future<void> _confirmSkip() async {
    if (_confirmingSkip || _saving || _status != ClientMealStatus.pending) {
      return;
    }
    _confirmingSkip = true;
    final mealName = widget.meal.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        void close(bool confirmed) {
          if (ModalRoute.of(dialogContext)?.isCurrent == true) {
            Navigator.pop(dialogContext, confirmed);
          }
        }

        return AlertDialog(
          title: const Text('Skip this meal?'),
          content: Text('Are you sure you want to skip $mealName?'),
          actions: [
            TextButton(
              onPressed: () => close(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => close(true),
              child: const Text('Confirm Skip'),
            ),
          ],
        );
      },
    );
    _confirmingSkip = false;
    if (confirmed != true || !mounted) return;
    await _save(ClientMealStatus.skipped);
  }

  Future<void> _save(ClientMealStatus status) async {
    final save = widget.onSave;
    if (save == null || _status != ClientMealStatus.pending || _saving) return;
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      final saved = await save(status);
      if (!mounted) return;
      setState(() {
        _alreadyRecorded = saved.alreadyRecorded || saved.status != status;
        _saving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final meal = widget.meal;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = _status;
    final (icon, background, foreground) = switch (status) {
      ClientMealStatus.pending => (
        Icons.schedule_outlined,
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
      ClientMealStatus.logged => (
        Icons.check_circle_outline,
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      ClientMealStatus.skipped => (
        Icons.skip_next_outlined,
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(meal.name, style: theme.textTheme.titleSmall),
            ),
            if (widget.showStatus)
              Semantics(
                liveRegion: true,
                child: Chip(
                  avatar: Icon(icon, size: 16, color: foreground),
                  label: Text(status.label),
                  backgroundColor: background,
                  labelStyle: TextStyle(color: foreground),
                  side: BorderSide.none,
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
        Text(switch (meal.time) {
          final time? =>
            dietMealTime(time)?.format(context) ?? 'Time not scheduled',
          null => 'Time not scheduled',
        }),
        for (final food in meal.foods)
          Text('${food.name} · ${food.portion ?? 'portion not specified'}'),
        if (_saving) const Text('Saving…'),
        if (_alreadyRecorded)
          Semantics(
            liveRegion: true,
            child: Text('This meal was already ${status.name}.'),
          ),
        if (status == ClientMealStatus.pending &&
            widget.onSave != null &&
            !_saving) ...[
          if (_saveFailed)
            Text(
              'Could not save this meal. Refresh and try again.',
              style: TextStyle(color: colors.error),
            ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: () => _save(ClientMealStatus.logged),
                child: const Text('Log Meal'),
              ),
              OutlinedButton(
                onPressed: _confirmSkip,
                child: const Text('Skip Meal'),
              ),
            ],
          ),
        ],
        ?widget.photoPicker,
      ],
    );
  }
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
    required this.content,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final Widget content;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final leading = Icon(icon, color: colors.primary, size: 21);
    final heading = Text(title, style: theme.textTheme.titleMedium);
    final body = DefaultTextStyle.merge(
      style: theme.textTheme.bodySmall,
      child: content,
    );
    return Material(
      color: theme.brightness == Brightness.dark
          ? colors.surfaceContainer
          : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: onTap == null
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  leading,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [heading, body],
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 48,
                    leading: leading,
                    title: heading,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onTap,
                  ),
                  body,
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
