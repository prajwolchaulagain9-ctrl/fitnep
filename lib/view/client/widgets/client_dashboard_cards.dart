import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/client/meal_adherence.dart';
import '../../../model/client/client_meal_record.dart';
import '../../../model/client/client_meals.dart';
import '../../../model/client/meal_photo_review.dart';
import '../../../repo/authorization/published_diet_plan_cache.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/client/meal_photo_feedback_controller.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart';
import '../../routes/app_routes.dart';
import '../../shared/day_stepper.dart';
import '../../shared/status_badges.dart';
import 'meal_photo_picker_button.dart';
import 'meal_photo_feedback_card.dart';
import 'food_alternatives.dart';
import 'food_swap_sheet.dart';

/// Opens the Meals page from My Plan, also in the saved-plan view offline.
class ClientMealsShortcut extends StatelessWidget {
  const ClientMealsShortcut({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FitActionCard(
    icon: Icons.schedule_outlined,
    title: 'Meals',
    subtitle: 'Today’s meals, how you followed them and your photos.',
    onTap: onTap,
  );
}

/// The client's planned meals for one day, with how each one was followed.
class ClientDailyMeals extends ConsumerStatefulWidget {
  const ClientDailyMeals({required this.clientId, this.savedPlan, super.key});

  final String clientId;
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
          ref.invalidate(dailyMealPhotoFeedbackProvider);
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
          DayStepper(
            label: MaterialLocalizations.of(context)
                .formatFullDate(calendarDate),
            caption: planDay == null ? null : 'Plan Day $planDay',
            onPrevious: step(-1),
            onNext: step(1),
          ),
        if (saved != null)
          FitNotice(
            tone: FitTone.warning,
            icon: Icons.cloud_off_outlined,
            message: 'Offline · showing saved meals',
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: const Text('Refresh meals'),
            ),
          ),
        (saved == null ? schedule : AsyncData(saved)).when(
          skipLoadingOnRefresh:
              schedule.hasValue && schedule.value?.date == date,
          loading: () => const FitLoadingState(label: 'Loading meals…'),
          error: (error, _) {
            final help = clientMealLoadHelp(error);
            return FitInlineError(
              title: help == null ? null : 'Could not load meals.',
              message: help ?? 'Could not load meals.',
              onRetry: () => ref.invalidate(provider),
            );
          },
          data: (schedule) {
            if (schedule.startUnavailable) {
              return const _NoMeals(
                'Your diet plan start date is unavailable.',
              );
            }
            final date = schedule.date;
            final period = schedule.period;
            if (schedule.planNotStarted ||
                (date != null &&
                    period != null &&
                    date.compareTo(period.start) < 0)) {
              return const _NoMeals('Your diet plan has not started yet.');
            }
            if (date != null &&
                period != null &&
                date.compareTo(period.end) > 0) {
              return const _NoMeals('Your diet plan has ended.');
            }
            final day = schedule.day;
            if (day == null || day.meals.isEmpty) {
              return const _NoMeals(
                'No meals scheduled',
                message: 'There are no meals assigned to you for this day.',
              );
            }
            final isToday = schedule.date == schedule.today;
            final canMark = isToday && saved == null && savedPlan == null;
            final editWindowMessage = !isToday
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
              showStatus: savedPlan == null,
              isLive: saved == null && savedPlan == null,
              editWindowMessage: editWindowMessage,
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

class _DailyMealContent extends ConsumerStatefulWidget {
  const _DailyMealContent({
    required this.clientId,
    required this.day,
    required this.showStatus,
    required this.isLive,
    required this.editWindowMessage,
    required this.onSave,
    super.key,
  });

  final String clientId;
  final ClientMealDay day;
  final bool showStatus;
  final bool isLive;
  final String? editWindowMessage;
  final Future<ClientMealSaveResult> Function(
    String mealKey,
    MealAdherenceStatus adherence,
    String? note,
    bool edit,
  )?
  onSave;

  @override
  ConsumerState<_DailyMealContent> createState() => _DailyMealContentState();
}

class _DailyMealContentState extends ConsumerState<_DailyMealContent> {
  static const _adherenceService = MealAdherenceService();

  final _confirmedRecords = <String, ClientMealRecord>{};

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
    final textTheme = Theme.of(context).textTheme;
    final feedbackProvider = dailyMealPhotoFeedbackProvider((
      clientId: widget.clientId,
      date: widget.day.date,
    ));
    final feedback = widget.isLive ? ref.watch(feedbackProvider) : null;
    final reviewsByMeal = <String, List<MealPhotoReview>>{};
    for (final review in feedback?.asData?.value ?? const <MealPhotoReview>[]) {
      final meal = review.meal;
      if (meal != null &&
          meal.planId == widget.day.planId &&
          meal.planVersion == widget.day.version) {
        (reviewsByMeal[meal.mealKey] ??= []).add(review);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (widget.showStatus)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.xs,
            children: [
              Semantics(
                header: true,
                child: Text('Daily adherence', style: textTheme.titleSmall),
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
        if (widget.showStatus &&
            meals.any(
              (meal) =>
                  widget.day.recordedBefore.contains(meal.key) &&
                  _adherenceFor(meal.key) == null,
            ))
          const FitNotice(
            key: Key('meals_recorded_before_notice'),
            message:
                'Your plan was updated today. Meals you had already recorded '
                'still count for today’s goals.',
          ),
        if (widget.editWindowMessage case final message?)
          Text(
            message,
            key: const Key('meal_edit_window_notice'),
            style: textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        for (final meal in meals) ...[
          _MealDetails(
            key: ValueKey(meal.key),
            meal: meal,
            swapTarget: widget.isLive
                ? (clientId: widget.clientId, day: widget.day)
                : null,
            showStatus: widget.showStatus,
            adherence: _adherenceFor(meal.key),
            recordedBefore: widget.day.recordedBefore.contains(meal.key),
            note: _recordFor(meal.key)?.note,
            readOnlyMessage: widget.editWindowMessage,
            photoPicker: MealPhotoPickerButton(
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
          for (final review
              in reviewsByMeal[meal.key] ?? const <MealPhotoReview>[])
            MealPhotoFeedbackCard(
              key: ValueKey(review.photoId),
              review: review,
              onOpenPhoto: () => context.push<void>(
                AppRoutes.clientMealPhotoPreview(review.photoId),
              ),
            ),
        ],
        if (feedback?.hasError ?? false)
          FitInlineError(
            message: 'Could not load meal photo feedback.',
            onRetry: () => ref.invalidate(feedbackProvider),
          ),
      ],
    );
  }
}

class _MealDetails extends StatelessWidget {
  const _MealDetails({
    required this.swapTarget,
    required this.meal,
    required this.photoPicker,
    required this.showStatus,
    required this.adherence,
    required this.recordedBefore,
    required this.note,
    required this.readOnlyMessage,
    required this.canMark,
    required this.onSave,
    super.key,
  });

  final ({String clientId, ClientMealDay day})? swapTarget;
  final ClientMeal meal;
  final MealPhotoPickerButton photoPicker;
  final bool showStatus;
  final MealAdherenceStatus? adherence;

  /// Recorded today in the plan version this one replaced.
  final bool recordedBefore;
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
    final result = await showFitSheet<_MealSheetResult>(
      context,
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
    ScaffoldMessenger.of(context).showMessage(
      result.edited ? 'Meal updated to $label.' : 'Meal saved as $label.',
      tone: FitTone.success,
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
          borderRadius: AppRadius.medium,
          onTap: () => _openSheet(context, editing: false),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.hairline,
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
                        child: recordedBefore && adherence == null
                            ? const StatusChip(
                                label: 'Recorded before plan update',
                                tone: FitTone.neutral,
                                icon: Icons.history_rounded,
                              )
                            : _AdherenceChip(adherence: adherence),
                      ),
                  ],
                ),
                Text(switch (meal.time) {
                  final time? =>
                    dietMealTime(time)?.format(context) ?? 'Time not scheduled',
                  null => 'Time not scheduled',
                }),
                for (final (index, food) in meal.foods.indexed) ...[
                  Text(
                    '${food.name} · ${food.portion ?? 'portion not specified'}',
                  ),
                  if (swapTarget case final target?)
                    FoodSwapButton(
                      clientId: target.clientId,
                      day: target.day,
                      meal: meal,
                      index: index,
                    )
                  else
                    FoodAlternativesButton(
                      food.name,
                      food.portion,
                      foodId: food.foodId,
                    ),
                ],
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
                ? OutlinedButton.icon(
                    key: ValueKey('mark_meal_${meal.key}'),
                    onPressed: () => _openSheet(context, editing: true),
                    icon: const Icon(Icons.edit_note_rounded),
                    label: const Text('Mark meal status'),
                  )
                : TextButton.icon(
                    key: ValueKey('edit_meal_${meal.key}'),
                    onPressed: () => _openSheet(context, editing: true),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
          ),
        photoPicker,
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

class _AdherenceChip extends StatelessWidget {
  const _AdherenceChip({required this.adherence});

  final MealAdherenceStatus? adherence;

  @override
  Widget build(BuildContext context) => StatusChip(
    label: adherence?.label ?? 'Pending',
    tone: mealAdherenceTone(adherence),
    icon: mealAdherenceIcon(adherence),
  );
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
      child: FitSheetBody(
        title: 'Meal details',
        trailing: IconButton(
          tooltip: 'Close meal details',
          onPressed: _saving ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              Text(meal.name, style: theme.textTheme.titleMedium),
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
                for (final food in meal.foods) ...[
                  Text(
                    '${food.name} · ${food.portion ?? 'Portion not specified'}',
                  ),
                  FoodAlternativesButton(
                    food.name,
                    food.portion,
                    foodId: food.foodId,
                  ),
                ],
              const Divider(height: 1),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Current status', style: theme.textTheme.titleSmall),
                  Semantics(
                    liveRegion: true,
                    child: _AdherenceChip(adherence: current),
                  ),
                ],
              ),
              if (!_editing) ...buildSummary(theme, colors, current),
              if (_editing) ...buildEditor(theme),
            ],
          ),
        ],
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
          label: const Text('Mark meal status'),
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
          widget.readOnlyMessage ?? 'You can mark or edit meals only on the scheduled day in Nepal time.',
          key: const Key('meal_sheet_read_only_notice'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
    ];
  }

  List<Widget> buildEditor(ThemeData theme) => [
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
    if (_error case final message?) FitErrorText(message),
    FilledButton(
      key: const Key('save_meal_status_button'),
      onPressed: _selected == null || _saving ? null : _save,
      child: Text(_saving ? 'Saving…' : 'Save meal status'),
    ),
    TextButton(
      onPressed: _saving ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
  ];
}

/// Why there are no meals to show for the chosen day.
class _NoMeals extends StatelessWidget {
  const _NoMeals(this.title, {this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) => FitEmptyState(
    icon: Icons.event_busy_outlined,
    title: title,
    message: message,
  );
}
