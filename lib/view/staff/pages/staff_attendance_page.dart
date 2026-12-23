import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/staff/staff_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/day_stepper.dart';
import '../../shared/formats.dart';
import '../widgets/attendance_entry.dart';

/// The signed-in staff member's own shifts, approved exceptions and attendance,
/// one week (Sunday to Saturday) at a time. Checking in and out is on the
/// Shifts tab.
class StaffAttendancePage extends ConsumerStatefulWidget {
  const StaffAttendancePage({super.key});

  @override
  ConsumerState<StaffAttendancePage> createState() =>
      _StaffAttendancePageState();
}

class _StaffAttendancePageState extends ConsumerState<StaffAttendancePage> {
  late final AppLifecycleListener _lifecycle;
  late DateTime _week = _thisWeek;

  DateTime get _thisWeek =>
      weekStartOf(nepalDate(ref.read(teamScheduleClockProvider)()));

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _move(int weeks) =>
      setState(() => _week = _week.add(Duration(days: 7 * weeks)));

  Future<void> _refresh() async {
    final error = await ref
        .read(ownAttendanceProvider(attendanceWeek(_week)).notifier)
        .refresh();
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showMessage(
      friendlyErrorMessage(error, action: 'refresh your attendance'),
      tone: FitTone.danger,
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = attendanceWeek(_week);
    final attendance = ref.watch(ownAttendanceProvider(range));
    final isThisWeek = _week == _thisWeek;
    return Scaffold(
      appBar: const FitAppBar(title: 'My attendance'),
      body: FitPageList(
        onRefresh: _refresh,
        children: [
          DayStepper(
            label: formatDateRange(range.from, range.to),
            caption: isThisWeek ? 'This week' : null,
            previousKey: const Key('attendance_previous_week'),
            nextKey: const Key('attendance_next_week'),
            previousTooltip: 'Previous week',
            nextTooltip: 'Next week',
            onPrevious: () => _move(-1),
            onNext: () => _move(1),
          ),
          if (!isThisWeek)
            Center(
              child: TextButton.icon(
                key: const Key('attendance_this_week'),
                onPressed: () => setState(() => _week = _thisWeek),
                icon: const Icon(Icons.today_rounded),
                label: const Text('Go to this week'),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          attendance.when(
            skipLoadingOnReload: true,
            loading: () =>
                const FitLoadingState(label: 'Loading your attendance'),
            error: (error, _) =>
                error is AuthorizationRequestFailure && error.statusCode == 403
                ? const FitErrorState.noAccess()
                : FitErrorState(
                    title: 'Could not load your attendance',
                    message: friendlyErrorMessage(
                      error,
                      action: 'load your attendance',
                    ),
                    onRetry: ref
                        .read(ownAttendanceProvider(range).notifier)
                        .retry,
                  ),
            data: _items,
          ),
        ],
      ),
    );
  }

  Widget _items(AttendancePeriod period) => period.items.isEmpty
      ? const FitEmptyState(
          key: Key('attendance_empty'),
          icon: Icons.event_busy_outlined,
          title: 'Nothing this week',
          message: 'You have no shifts or approved exceptions in this week.',
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            Text(
              'Times are Nepal time.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final item in period.items)
              FitCard(
                key: ValueKey('attendance_${item.attendanceId}'),
                child: AttendanceEntry(item: item, showDate: true),
              ),
          ],
        );
}
