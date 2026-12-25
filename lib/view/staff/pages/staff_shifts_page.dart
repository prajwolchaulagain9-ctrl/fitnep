import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/my_attendance_card.dart';
import '../widgets/team_schedule_day.dart';
import '../widgets/team_schedule_view.dart';

/// The staff Shifts tab: the signed-in person's own attendance today, then who
/// works when, one week at a time, in Nepal time. The schedule is read-only:
/// admins manage the shifts.
class StaffShiftsPage extends ConsumerWidget {
  const StaffShiftsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: const FitAppBar(title: 'Team schedule'),
    body: TeamScheduleView(
      provider: teamScheduleProvider,
      header: const MyAttendanceCard(),
      onRefresh: () => ref
          .read(ownAttendanceProvider(currentAttendanceRangeOf(ref)).notifier)
          .refresh(),
      marksOf: (week) => (
        isMarked: week.hasOwnShiftOn,
        dayLabel: 'you have a shift',
        summary: switch (week.ownShiftCount) {
          0 => null,
          1 => 'You have 1 shift in this week',
          final count => 'You have $count shifts in this week',
        },
      ),
      dayBuilder: (week, day) => TeamScheduleDay(week: week, day: day),
    ),
  );
}
