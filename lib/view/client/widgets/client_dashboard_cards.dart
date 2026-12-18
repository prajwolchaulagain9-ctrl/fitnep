import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/client/meal_adherence.dart';
import '../../../model/client/client_meal_record.dart';
import '../../../model/client/client_meals.dart';
import '../../../repo/authorization/published_diet_plan_cache.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../../widgets/empty_state_widget.dart';
import '../../../widgets/loading_message.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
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
            final canMark =
                !widget.isPreview &&
                isToday &&
                saved == null &&
                savedPlan == null;
            final editWindowMessage = !widget.isPreview && !isToday
                ? (date != null &&
                          schedule.today != null &&
                          date.compareTo(schedule.today!) < 0
                      ? 'The edit window has closed for this day. Meals can be edited only on the scheduled day in Nepal time.'
                      : 'Meals can be recorded or edited only on the scheduled day in Nepal time.')
                : null;
            return _DailyMealContent(
              key: ValueKey((clientId, day.planId, day.version, day.date)),
              clientId: clientId,
              day: day,
              isPreview: widget.isPreview,
              showStatus: savedPlan == null,
              editWindowMessage: editWindowMessage,
              readOnlyMessage: widget.isPreview
                  ? 'Meal tracking is view-only in preview.'
                  : editWindowMessage,
              onSave: canMark
                  ? (mealKey, adherence, note, edit) =>
                        ref.read(saveClientMealStatusProvider)(
                          clientId,
                          day,
                          mealKey,
                          adherence == MealAdherenceStatus.skipped
                              ? ClientMealStatus.skipped
                              : ClientMealStatus.logged,
                          adherenceStatus: adherence,
                          note: note,
                          edit: edit,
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
    required this.editWindowMessage,
    required this.readOnlyMessage,
    required this.onSave,
    super.key,
  });

  final String clientId;
  final ClientMealDay day;
  final bool isPreview;
  final bool showStatus;
  final String? editWindowMessage;
  final String? readOnlyMessage;
  final Future<ClientMealSaveResult> Function(
    String mealKey,
    MealAdherenceStatus adherence,
    String? note,
    bool edit,
  )?
  onSave;

  @override
  State<_DailyMealContent> createState() => _DailyMealContentState();
}

class _DailyMealContentState extends State<_DailyMealContent> {
  static const _previewMealCount = 4;
  static const _adherenceService = MealAdherenceService();

  final _confirmedRecords = <String, ClientMealRecord>{};
  bool _showAllMeals = false;

  ClientMealRecord? _recordFor(String mealKey) {
    final confirmed = _confirmedRecords[mealKey];
    final saved = widget.day.records[mealKey];
    if (confirmed == null) return saved;
    if (saved == null) return confirmed;
    return confirmed.updatedAt.isBefore(saved.updatedAt) ? saved : confirmed;
  }

  MealAdherenceStatus? _adherenceFor(String mealKey) {
    final record = _recordFor(mealKey);
    if (record != null) return record.adherenceStatus;
    return switch (widget.day.statuses[mealKey]) {
      ClientMealStatus.logged => MealAdherenceStatus.followed,
      ClientMealStatus.skipped => MealAdherenceStatus.skipped,
      _ => null,
    };
  }

  Future<ClientMealSaveResult> _save(
    String mealKey,
    MealAdherenceStatus adherence,
    String? note,
    bool edit,
  ) async {
    final save = widget.onSave;
    if (save == null) {
      throw StateError('Meal tracking is not available.');
    }
    final saved = await save(mealKey, adherence, note, edit);
    if (mounted) {
      final meal = widget.day.meals.firstWhere((meal) => meal.key == mealKey);
      final now = DateTime.now().toUtc();
      final record =
          saved.record ??
          ClientMealRecord(
            clientId: widget.clientId,
            planId: widget.day.planId,
            planVersion: widget.day.version,
            mealId: mealKey,
            mealName: meal.name,
            trackingState: MealTrackingState.logged,
            adherenceStatus: adherence,
            note: note,
            localDate: widget.day.date,
            timezone: nepalTimezone,
            loggedAt: now,
            updatedAt: now,
          );
      setState(() => _confirmedRecords[mealKey] = record);
    }
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final meals = widget.day.meals;
    final save = widget.onSave;
    final adherence = _adherenceService.calculateForDay(
      clientId: widget.clientId,
      day: widget.day,
      overrides: _confirmedRecords.values,
    );
    final total = adherence.scheduledMeals;
    final canExpand = widget.isPreview && total > _previewMealCount;
    final visibleMeals = canExpand && !_showAllMeals
        ? meals.take(_previewMealCount)
        : meals;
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
                child: Text('Daily Adherence', style: textTheme.titleSmall),
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Adherence: ${adherence.roundedPercentage}%',
                  key: const Key('daily_adherence_percentage'),
                  style: textTheme.labelLarge,
                ),
              ),
              LinearProgressIndicator(
                value: adherence.fraction,
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
                semanticsLabel: 'Daily meal adherence',
              ),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text('Total meals: $total'),
                  Text('Reported meals: ${adherence.reportedMeals}'),
                  Text('Pending meals: ${adherence.pendingMeals}'),
                ],
              ),
            ],
          ),
        if (widget.editWindowMessage case final message?)
          Text(
            message,
            key: const Key('meal_edit_window_notice'),
            style: textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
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
            adherence: _adherenceFor(meal.key),
            note: _recordFor(meal.key)?.note,
            readOnlyMessage: widget.readOnlyMessage,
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
            canMark: save != null,
            onSave: save == null
                ? null
                : (adherence, note, edit) =>
                      _save(meal.key, adherence, note, edit),
          ),
      ],
    );
  }
}

class _MealDetails extends StatelessWidget {
  const _MealDetails({
    required this.meal,
    required this.photoPicker,
    required this.showStatus,
    required this.adherence,
    required this.note,
    required this.readOnlyMessage,
    required this.canMark,
    required this.onSave,
    super.key,
  });

  final ClientMeal meal;
  final MealPhotoPickerButton? photoPicker;
  final bool showStatus;
  final MealAdherenceStatus? adherence;
  final String? note;
  final String? readOnlyMessage;
  final bool canMark;
  final Future<ClientMealSaveResult> Function(
    MealAdherenceStatus adherence,
    String? note,
    bool edit,
  )?
  onSave;

  Future<void> _openSheet(BuildContext context, {required bool editing}) async {
    final save = onSave;
    final result = await showModalBottomSheet<_MealSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => _MealTrackingSheet(
        meal: meal,
        adherence: adherence,
        note: note,
        canEdit: canMark,
        startEditing: editing && canMark,
        readOnlyMessage: readOnlyMessage,
        onSave: save,
      ),
    );
    if (result == null || !context.mounted) return;
    final label = result.status.label;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result.edited ? 'Meal updated to $label.' : 'Meal saved as $label.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        InkWell(
          key: ValueKey('meal_card_${meal.key}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openSheet(context, editing: false),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(meal.name, style: theme.textTheme.titleSmall),
                    ),
                    if (showStatus)
                      Semantics(
                        liveRegion: true,
                        child: _AdherenceChip(adherence: adherence),
                      ),
                  ],
                ),
                Text(switch (meal.time) {
                  final time? =>
                    dietMealTime(time)?.format(context) ?? 'Time not scheduled',
                  null => 'Time not scheduled',
                }),
                for (final food in meal.foods)
                  Text(
                    '${food.name} · ${food.portion ?? 'portion not specified'}',
                  ),
                if (note case final value? when value.isNotEmpty)
                  Text('Note: $value', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
        if (canMark)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: adherence == null
                ? FilledButton.tonalIcon(
                    key: ValueKey('mark_meal_${meal.key}'),
                    onPressed: () => _openSheet(context, editing: true),
                    icon: const Icon(Icons.edit_note_rounded),
                    label: const Text('Mark Meal Status'),
                  )
                : TextButton.icon(
                    key: ValueKey('edit_meal_${meal.key}'),
                    onPressed: () => _openSheet(context, editing: true),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
          ),
        ?photoPicker,
      ],
    );
  }
}

typedef _MealSheetResult = ({MealAdherenceStatus status, bool edited});

String _adherenceHelp(MealAdherenceStatus status) => switch (status) {
  MealAdherenceStatus.followed => 'You ate the meal as planned.',
  MealAdherenceStatus.partlyFollowed =>
    'You ate some of it or changed the portions.',
  MealAdherenceStatus.replaced => 'You ate a different food or meal instead.',
  MealAdherenceStatus.skipped => 'You did not eat this meal.',
};

(IconData, Color, Color) _adherenceStyle(
  BuildContext context,
  MealAdherenceStatus? adherence,
) {
  final colors = Theme.of(context).colorScheme;
  return switch (adherence) {
    null => (
      Icons.schedule_outlined,
      colors.surfaceContainerHighest,
      colors.onSurfaceVariant,
    ),
    MealAdherenceStatus.followed => (
      Icons.check_circle_outline,
      colors.primaryContainer,
      colors.onPrimaryContainer,
    ),
    MealAdherenceStatus.partlyFollowed => (
      Icons.pie_chart_outline,
      colors.secondaryContainer,
      colors.onSecondaryContainer,
    ),
    MealAdherenceStatus.replaced => (
      Icons.swap_horiz_rounded,
      colors.tertiaryContainer,
      colors.onTertiaryContainer,
    ),
    MealAdherenceStatus.skipped => (
      Icons.skip_next_outlined,
      colors.surfaceContainerHighest,
      colors.onSurfaceVariant,
    ),
  };
}

class _AdherenceChip extends StatelessWidget {
  const _AdherenceChip({required this.adherence});

  final MealAdherenceStatus? adherence;

  @override
  Widget build(BuildContext context) {
    final (icon, background, foreground) = _adherenceStyle(context, adherence);
    return Chip(
      avatar: Icon(icon, size: 16, color: foreground),
      label: Text(adherence?.label ?? 'Pending'),
      backgroundColor: background,
      labelStyle: TextStyle(color: foreground),
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _MealTrackingSheet extends StatefulWidget {
  const _MealTrackingSheet({
    required this.meal,
    required this.adherence,
    required this.note,
    required this.canEdit,
    required this.startEditing,
    required this.readOnlyMessage,
    required this.onSave,
  });

  final ClientMeal meal;
  final MealAdherenceStatus? adherence;
  final String? note;
  final bool canEdit;
  final bool startEditing;
  final String? readOnlyMessage;
  final Future<ClientMealSaveResult> Function(
    MealAdherenceStatus adherence,
    String? note,
    bool edit,
  )?
  onSave;

  @override
  State<_MealTrackingSheet> createState() => _MealTrackingSheetState();
}

class _MealTrackingSheetState extends State<_MealTrackingSheet> {
  late bool _editing = widget.startEditing;
  late MealAdherenceStatus? _selected = widget.adherence;
  late final TextEditingController _note = TextEditingController(
    text: widget.note ?? '',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final selected = _selected;
    final save = widget.onSave;
    if (selected == null || save == null || _saving) return;
    final edit = widget.adherence != null;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await save(selected, _note.text, edit);
      if (!mounted) return;
      final applied = saved.record?.adherenceStatus ?? selected;
      if (edit &&
          saved.record != null &&
          saved.record!.adherenceStatus != selected) {
        setState(() {
          _saving = false;
          _error = 'This meal is already saved. Refresh and try again.';
        });
        return;
      }
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop((status: applied, edited: edit));
      }
    } on AuthorizationFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = failure.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'Could not save this meal. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final meal = widget.meal;
    final time = switch (meal.time) {
      final value? => dietMealTime(value)?.format(context) ?? 'Not scheduled',
      null => 'Not scheduled',
    };
    final current = widget.adherence;
    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 16),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Meal details',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close meal details',
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                meal.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text('Scheduled time: $time', style: theme.textTheme.bodyMedium),
              Text('Recommended foods', style: theme.textTheme.titleSmall),
              if (meal.foods.isEmpty)
                Text(
                  'No foods listed.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                for (final food in meal.foods)
                  Text(
                    '${food.name} · ${food.portion ?? 'Portion not specified'}',
                  ),
              const Divider(height: 1),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Current status',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: _AdherenceChip(adherence: current),
                  ),
                ],
              ),
              if (!_editing) ...buildSummary(theme, colors, current),
              if (_editing) ...buildEditor(theme, colors),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> buildSummary(
    ThemeData theme,
    ColorScheme colors,
    MealAdherenceStatus? current,
  ) {
    return [
      if (widget.note case final value? when value.isNotEmpty)
        Text('Note: $value', style: theme.textTheme.bodyMedium),
      if (widget.canEdit && current == null)
        FilledButton.icon(
          key: const Key('mark_meal_status_button'),
          onPressed: () => setState(() => _editing = true),
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('Mark Meal Status'),
        ),
      if (widget.canEdit && current != null)
        OutlinedButton.icon(
          key: const Key('edit_meal_status_button'),
          onPressed: () => setState(() => _editing = true),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edit'),
        ),
      if (!widget.canEdit)
        Text(
          widget.readOnlyMessage ??
              'You can mark or edit meals only on the scheduled day in Nepal time.',
          key: const Key('meal_sheet_read_only_notice'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
    ];
  }

  List<Widget> buildEditor(ThemeData theme, ColorScheme colors) => [
    Text('Select meal status', style: theme.textTheme.titleSmall),
    RadioGroup<MealAdherenceStatus>(
      groupValue: _selected,
      onChanged: _saving
          ? (_) {}
          : (value) => setState(() {
              _selected = value;
              _error = null;
            }),
      child: Column(
        children: [
          for (final status in MealAdherenceStatus.values)
            RadioListTile<MealAdherenceStatus>(
              key: ValueKey('meal_status_${status.apiValue}'),
              value: status,
              contentPadding: EdgeInsets.zero,
              title: Text(status.label),
              subtitle: Text(_adherenceHelp(status)),
            ),
        ],
      ),
    ),
    TextField(
      key: const Key('meal_note_field'),
      controller: _note,
      enabled: !_saving,
      maxLength: maxMealNoteLength,
      minLines: 2,
      maxLines: 4,
      decoration: const InputDecoration(
        labelText: 'Note (optional)',
        hintText: 'Add a short note about this meal',
        counterText: '',
      ),
    ),
    if (_error case final message?)
      Semantics(
        liveRegion: true,
        child: Text(message, style: TextStyle(color: colors.error)),
      ),
    FilledButton(
      key: const Key('save_meal_status_button'),
      onPressed: _selected == null || _saving ? null : _save,
      child: Text(_saving ? 'Saving…' : 'Save Meal Status'),
    ),
    TextButton(
      onPressed: _saving ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
  ];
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
  const ClientHydrationPreview({required this.clientId, super.key});

  final String clientId;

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
              'Log your daily water intake and track progress toward your target.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: 48,
              leading: Icon(Icons.water_drop_outlined, color: colors.primary),
              title: const Text('Log water intake'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.clientWaterIntake),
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
