import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/client_meals.dart';
import '../../../repo/notifications/android_meal_reminders.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/notifications/meal_reminder_sync.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/empty_state_widget.dart';
import '../../../widgets/loading_message.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart';

class ClientMealsPage extends ConsumerStatefulWidget {
  const ClientMealsPage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientMealsPage> createState() => _ClientMealsPageState();
}

class _ClientMealsPageState extends ConsumerState<ClientMealsPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    if (AndroidMealReminders.supported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.invalidate(mealReminderSyncProvider);
      });
    }
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (ModalRoute.isCurrentOf(context) ?? true) {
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
  Widget build(BuildContext context) => AppPage(
    title: 'Meals',
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.all(16),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _scheduleContent(context),
      ),
    ),
  );

  Widget _scheduleContent(BuildContext context) {
    final clientId = widget.clientId;
    final provider = clientDailyMealsProvider(clientId);
    final schedule = ref.watch(provider);
    final selection = clientMealDateProvider(clientId);
    final selectedDate = ref.watch(selection);
    final date = selectedDate ?? schedule.value?.date;
    final planDay = schedule.value?.date == date
        ? schedule.value?.planDay
        : null;
    final calendarDate = date == null
        ? null
        : DateTime.parse('${date}T00:00:00Z');

    final navigation = ref.read(selection.notifier);
    VoidCallback? step(int days) => navigation.canStep(schedule, days)
        ? () => navigation.step(ref.read(provider), days)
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
        schedule.when(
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
              day: day,
              onSave: isToday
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
  const _DailyMealContent({required this.day, required this.onSave, super.key});

  final ClientMealDay day;
  final Future<ClientMealSaveResult> Function(String, ClientMealStatus)? onSave;

  @override
  State<_DailyMealContent> createState() => _DailyMealContentState();
}

class _DailyMealContentState extends State<_DailyMealContent> {
  final _confirmedStatuses = <String, ClientMealStatus>{};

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
    final completion = logged / total;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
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
        for (final meal in meals)
          _MealDetails(
            key: ValueKey(meal.key),
            meal: meal,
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
    required this.readStatus,
    required this.onSave,
    super.key,
  });

  final ClientMeal meal;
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
        Text(
          dietMealTime(meal.time ?? '')?.format(context) ??
              'Time not scheduled',
        ),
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
      ],
    );
  }
}
