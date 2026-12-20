import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/dietitian/dietitian_meal_adherence.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_meal_adherence_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/day_stepper.dart';
import '../../shared/status_badges.dart';

/// Meal adherence inside the existing dietitian client profile. It reads the
/// same backend calculation and Flutter [MealAdherenceService] as the client
/// dashboard, and keeps pending meals distinct from explicit skipped reports.
class DietitianMealAdherenceSection extends ConsumerWidget {
  const DietitianMealAdherenceSection({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(dietitianMealAdherenceDateProvider(clientId));
    final state = ref.watch(dietitianMealAdherenceProvider(clientId));
    final day = state.value;
    final today = day?.today ?? nepalCalendarDateString();
    final date = selected ?? day?.scheduledDate ?? today;
    final dateNotifier = ref.read(
      dietitianMealAdherenceDateProvider(clientId).notifier,
    );

    void selectDate(String value) => dateNotifier.select(value);
    void stepDate(int days) => selectDate(_shiftDate(date, days));

    Future<void> pickDate() async {
      final current = _parseCalendarDate(date);
      final last = _parseCalendarDate(today);
      final picked = await showDatePicker(
        context: context,
        initialDate: current,
        firstDate: DateTime.utc(2020, 1, 1),
        lastDate: last,
        helpText: 'Select a meal adherence date',
      );
      if (picked != null) selectDate(_formatCalendarDate(picked));
    }

    final canGoNext = date.compareTo(today) < 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Meal adherence'),
        const SizedBox(height: 12),
        DayStepper(
          label: MaterialLocalizations.of(context)
              .formatFullDate(_parseCalendarDate(date)),
          caption: date == today ? 'Today' : null,
          previousKey: const ValueKey('dietitian_meal_adherence_previous'),
          dayKey: const ValueKey('dietitian_meal_adherence_date'),
          nextKey: const ValueKey('dietitian_meal_adherence_next'),
          onPrevious: () => stepDate(-1),
          onNext: canGoNext ? () => stepDate(1) : null,
          onPick: pickDate,
        ),
        const SizedBox(height: 12),
        state.when(
          skipLoadingOnRefresh: false,
          loading: () => FitCard(
            key: const ValueKey('dietitian_meal_adherence_loading'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 140),
              child: const FitLoadingState(label: 'Loading meal adherence'),
            ),
          ),
          error: (error, _) => _AdherenceError(
            error: error,
            onRetry: () =>
                ref.invalidate(dietitianMealAdherenceProvider(clientId)),
          ),
          data: (value) => value.hasScheduledMeals
              ? _AdherenceDay(day: value)
              : const FitEmptyState(
                  key: ValueKey('dietitian_meal_adherence_empty'),
                  icon: Icons.restaurant_menu_rounded,
                  title: 'No meals scheduled',
                  message: 'No published meals were scheduled for this date.',
                ),
        ),
      ],
    );
  }
}

class _AdherenceDay extends StatelessWidget {
  const _AdherenceDay({required this.day});

  final DietitianMealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final adherence = day.adherence;
    final theme = Theme.of(context);
    final plan = day.plan;
    final complete = adherence.isComplete;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FitCard(
          key: const ValueKey('dietitian_meal_adherence_summary'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Daily adherence', style: theme.textTheme.labelLarge),
                  StatusChip(
                    label: complete ? 'Completed' : 'In progress',
                    tone: complete ? FitTone.success : FitTone.info,
                    icon: complete
                        ? Icons.check_circle_outline_rounded
                        : Icons.timelapse_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Semantics(
                liveRegion: true,
                child: Text(
                  '${adherence.roundedPercentage}%',
                  key: const ValueKey('dietitian_meal_adherence_percentage'),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Semantics(
                label: 'Daily meal adherence',
                value: '${adherence.roundedPercentage}%',
                child: LinearProgressIndicator(
                  key: const ValueKey('dietitian_meal_adherence_progress'),
                  value: adherence.fraction,
                  minHeight: 8,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  Text(
                    'Reported meals: ${day.reportedMeals}',
                    key: const ValueKey('dietitian_meal_adherence_reported'),
                  ),
                  Text(
                    'Pending meals: ${day.pendingMeals}',
                    key: const ValueKey('dietitian_meal_adherence_pending'),
                  ),
                  Text('Scheduled meals: ${adherence.scheduledMeals}'),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                complete ? 'All scheduled meals have been reported.' : 'Based on reported meals; pending meals are not counted as skipped.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (plan != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusChip(
                      label: 'Plan v${plan.version}',
                      tone: FitTone.brand,
                      icon: Icons.menu_book_outlined,
                    ),
                    if (day.dayNumber case final number?)
                      Text('Plan Day $number'),
                    if (plan.title.isNotEmpty)
                      Text(plan.title, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ],
            ],
          ),
        ),
        for (final meal in day.meals) ...[
          const SizedBox(height: AppSpacing.md),
          _MealRecordCard(meal: meal),
        ],
      ],
    );
  }
}

class _MealRecordCard extends StatelessWidget {
  const _MealRecordCard({required this.meal});

  final DietitianMealAdherenceItem meal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = meal.note;
    final photoUrl = meal.photoUrl;
    return FitCard(
      key: ValueKey('dietitian_meal_${meal.key}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            meal.name,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                key: ValueKey('dietitian_meal_status_${meal.key}'),
                label: meal.statusLabel,
                tone: mealAdherenceTone(meal.adherenceStatus),
                icon: mealAdherenceIcon(meal.adherenceStatus),
              ),
              if (meal.scheduledTime case final time?)
                Text(
                  'Scheduled $time',
                  key: ValueKey('dietitian_meal_time_${meal.key}'),
                  style: theme.textTheme.bodySmall,
                ),
              Text(
                'Plan v${meal.planVersion}',
                key: ValueKey('dietitian_meal_plan_version_${meal.key}'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (meal.isPending) ...[
            const SizedBox(height: 8),
            Text(
              'Waiting for the client to report this meal.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: AppSpacing.md),
            FitNotice(
              key: ValueKey('dietitian_meal_note_${meal.key}'),
              tone: FitTone.neutral,
              icon: Icons.notes_rounded,
              message: 'Client note: $note',
            ),
          ],
          if (photoUrl != null) ...[
            const SizedBox(height: AppSpacing.md),
            ClipRRect(
              borderRadius: AppRadius.medium,
              child: Image.network(
                photoUrl,
                key: ValueKey('dietitian_meal_photo_${meal.key}'),
                width: double.infinity,
                height: 160,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Container(
                  height: 96,
                  color: theme.colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Text(
                    'Meal photo unavailable',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            ),
          ],
          if (meal.history.isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              key: ValueKey('dietitian_meal_history_${meal.key}'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: AppSpacing.sm),
              title: Text('Edit history (${meal.history.length})'),
              children: [
                for (final entry in meal.history.reversed)
                  _HistoryEntry(entry: entry),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HistoryEntry extends StatelessWidget {
  const _HistoryEntry({required this.entry});

  final DietitianMealEditHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wallClock = nepalWallClock(entry.editedAt);
    final localizations = MaterialLocalizations.of(context);
    final edited =
        '${localizations.formatMediumDate(wallClock)} '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(wallClock))}';
    final previous = entry.previousStatus?.label ?? 'Added';
    final noteChange = entry.noteChanged
        ? 'Note: ${entry.previousNote ?? 'none'} -> ${entry.updatedNote ?? 'none'}'
        : null;
    final photoChange = entry.photoChanged
        ? (entry.updatedPhotoUrl == null ? 'Photo removed' : 'Photo updated')
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$previous -> ${entry.updatedStatus.label}'),
          Text(
            edited,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (noteChange != null) Text(noteChange),
          if (photoChange != null) Text(photoChange),
        ],
      ),
    );
  }
}

class _AdherenceError extends StatelessWidget {
  const _AdherenceError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final failure = error is AuthorizationRequestFailure
        ? error as AuthorizationRequestFailure
        : null;
    if (failure?.statusCode == 401) {
      return const FitErrorState(
        key: ValueKey('dietitian_meal_adherence_permission_denied'),
        icon: Icons.lock_clock_outlined,
        title: 'Session ended',
        message: 'Your session has ended. Please sign in again.',
      );
    }
    if (failure?.statusCode == 403) {
      final sharingDisabled =
          failure?.apiCode == 'meal-adherence-sharing-required';
      return FitErrorState(
        key: const ValueKey('dietitian_meal_adherence_permission_denied'),
        icon: Icons.lock_outline_rounded,
        title: sharingDisabled
            ? 'Meal adherence not shared'
            : 'Meal adherence unavailable',
        message: sharingDisabled
            ? 'Ask the client to enable Share meal adherence in Privacy preferences.'
            : 'Only the assigned care team can view meal adherence, and the client may have restricted sharing for this account.',
      );
    }
    return FitErrorState(
      key: const ValueKey('dietitian_meal_adherence_error'),
      title: 'Could not load meal adherence',
      message: friendlyErrorMessage(error, action: 'load meal adherence'),
      onRetry: onRetry,
    );
  }
}

DateTime _parseCalendarDate(String value) =>
    DateTime.parse('${value}T00:00:00Z');

String _formatCalendarDate(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}-${two(value.month)}-${two(value.day)}';
}

String _shiftDate(String value, int days) =>
    _formatCalendarDate(_parseCalendarDate(value).add(Duration(days: days)));
