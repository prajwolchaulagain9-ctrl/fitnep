import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/day_stepper.dart';
import '../../shared/formats.dart';
import 'team_schedule_week_strip.dart';

/// The days that get a dot in the week, and what the dot means.
typedef ScheduleMarks = ({
  bool Function(DateTime day) isMarked,
  String dayLabel,

  /// Explains the dots below the week. Null when there are none.
  String? summary,
});

/// The body of a schedule page: one week at a time in Nepal time, with the
/// shifts of the chosen day. Staff read it; admins also change shifts through
/// what [dayBuilder] shows. It reads the week again when the user pulls down
/// or returns to the app.
class TeamScheduleView extends ConsumerStatefulWidget {
  const TeamScheduleView({
    required this.provider,
    required this.marksOf,
    required this.dayBuilder,
    this.header,
    this.onRefresh,
    this.hasFab = false,
    super.key,
  });

  final NotifierProvider<TeamScheduleController, TeamScheduleState> provider;
  final ScheduleMarks Function(TeamScheduleWeek week) marksOf;
  final Widget Function(TeamScheduleWeek week, DateTime day) dayBuilder;

  /// Shown above the week, such as the staff member's own attendance.
  final Widget? header;

  /// Reads [header] again when the user pulls down. Returns the error of a
  /// refresh that failed.
  final Future<Object?> Function()? onRefresh;
  final bool hasFab;

  @override
  ConsumerState<TeamScheduleView> createState() => _TeamScheduleViewState();
}

class _TeamScheduleViewState extends ConsumerState<TeamScheduleView> {
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    _markTodayAtMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  DateTime get _today => nepalDate(ref.read(teamScheduleClockProvider)());

  /// The night shift works through midnight, so "today" moves with the date.
  void _markTodayAtMidnight() {
    final now = ref.read(teamScheduleClockProvider)();
    final midnight = nepalWallClockToUtc(
      nepalDate(now).add(const Duration(days: 1)),
    );
    _midnight?.cancel();
    _midnight = Timer(
      midnight.difference(now) + const Duration(seconds: 1),
      () {
        if (!mounted) return;
        setState(() {});
        _markTodayAtMidnight();
      },
    );
  }

  void _onResume() {
    _markTodayAtMidnight();
    setState(() {});
    unawaited(_refresh());
  }

  Future<void> _refresh({bool pulled = false}) async {
    final errors = await Future.wait([
      ref.read(widget.provider.notifier).refresh(),
      if (pulled) ?widget.onRefresh?.call(),
    ]);
    final error = errors.nonNulls.firstOrNull;
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showMessage(
      friendlyErrorMessage(error, action: 'refresh the team schedule'),
      tone: FitTone.danger,
    );
  }

  @override
  Widget build(BuildContext context) {
    final schedule = ref.watch(widget.provider);
    final controller = ref.read(widget.provider.notifier);
    final today = _today;
    final selected = schedule.selectedDay;
    final start = schedule.weekStart;
    final week = schedule.week.value;
    final marks = week == null ? null : widget.marksOf(week);
    return FitPageList(
      onRefresh: () => _refresh(pulled: true),
      hasFab: widget.hasFab,
      children: [
        if (widget.header case final header?) ...[
          header,
          const SizedBox(height: AppSpacing.section),
        ],
        DayStepper(
          label: formatDateRange(start, start.add(const Duration(days: 6))),
          caption: start == weekStartOf(today) ? 'This week' : null,
          previousKey: const Key('team_schedule_previous_week'),
          nextKey: const Key('team_schedule_next_week'),
          previousTooltip: 'Previous week',
          nextTooltip: 'Next week',
          onPrevious: () => controller.moveWeeks(-1),
          onNext: () => controller.moveWeeks(1),
        ),
        if (selected != today)
          Center(
            child: TextButton.icon(
              key: const Key('team_schedule_today'),
              onPressed: controller.goToToday,
              icon: const Icon(Icons.today_rounded),
              label: const Text('Go to today'),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        TeamScheduleWeekStrip(
          start: start,
          selected: selected,
          today: today,
          isMarked: marks?.isMarked,
          markLabel: marks?.dayLabel,
          onSelected: controller.selectDay,
        ),
        if (marks?.summary case final summary?) ...[
          const SizedBox(height: AppSpacing.sm),
          _MarkSummary(summary),
        ],
        const SizedBox(height: AppSpacing.section),
        SectionHeader(
          title: DateFormat.MMMMEEEEd().format(selected),
          subtitle: selected == today ? 'Today · Nepal time' : 'Nepal time',
        ),
        const SizedBox(height: AppSpacing.md),
        schedule.week.when(
          skipLoadingOnReload: true,
          loading: () =>
              const FitLoadingState(label: 'Loading the team schedule'),
          error: (error, _) =>
              error is AuthorizationRequestFailure && error.statusCode == 403
              ? const FitErrorState.noAccess()
              : FitErrorState(
                  title: 'Could not load the schedule',
                  message: friendlyErrorMessage(
                    error,
                    action: 'load the team schedule',
                  ),
                  onRetry: controller.retry,
                ),
          data: (week) => widget.dayBuilder(week, selected),
        ),
      ],
    );
  }
}

/// Explains the dot in the week strip.
class _MarkSummary extends StatelessWidget {
  const _MarkSummary(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      key: const Key('team_schedule_own_count'),
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: AppSpacing.xs,
      children: [
        const ScheduleDot(),
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
