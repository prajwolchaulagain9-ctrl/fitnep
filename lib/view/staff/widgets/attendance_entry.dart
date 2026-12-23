import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/staff_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';
import 'team_schedule_day.dart';

/// One own shift or approved exception with its attendance, inside a card.
/// Times are Nepal time and every figure is the server's own.
class AttendanceEntry extends StatelessWidget {
  const AttendanceEntry({
    required this.item,
    this.showDate = false,
    this.action,
    super.key,
  });

  final AttendanceItem item;

  /// Names the day, where the page around it does not.
  final bool showDate;

  /// The Check in or Check out button.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final hours = shiftHours(
      nepalWallClock(item.startsAt),
      nepalWallClock(item.endsAt),
    );
    final attendance = item.attendance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title, style: theme.textTheme.titleMedium),
            Text(
              showDate
                  ? '${DateFormat.MMMEd().format(item.date)} · $hours'
                  : hours,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ],
        ),
        AttendanceChips(state: item.state, attendance: attendance),
        if (item.exceptionReason case final reason?)
          FitDetailRow(label: 'Reason for this exception', value: reason),
        if (attendance == null)
          ?_planned(theme, muted)
        else
          ..._recorded(attendance),
        ?action,
      ],
    );
  }

  Widget? _planned(ThemeData theme, Color muted) {
    final text = switch (item.state) {
      AttendanceState.upcoming =>
        'Check-in opens at ${attendanceTime(item.checkInOpensAt, item.date)}.',
      AttendanceState.checkInOpen when !item.canCheckIn =>
        'You can check in here once no other attendance is open.',
      AttendanceState.notCheckedIn => 'No check-in was recorded.',
      _ => null,
    };
    return text == null
        ? null
        : Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: muted));
  }

  List<Widget> _recorded(StaffAttendance attendance) {
    return [
      AttendanceFigures(attendance),
      if (attendance.state == AttendanceState.missingCheckout)
        const FitNotice(
          tone: FitTone.warning,
          title: 'You did not check out',
          message:
              'Self check-out has closed. An admin will review this '
              'attendance; no finish time is filled in by itself.',
        ),
      if (attendance.state == AttendanceState.finishUnverified ||
          attendance.isResolved)
        FitNotice(
          tone: FitTone.info,
          title: attendance.state == AttendanceState.finishUnverified
              ? 'Your finish time could not be verified'
              : 'An admin settled your missing check-out',
          message: _lines([
            if (attendance.state == AttendanceState.finishUnverified)
              'No hours are recorded for this shift.',
            if (attendance.resolutionReason case final reason?)
              'Reason: $reason',
          ]),
        ),
      if (attendance.extraStatus != ExtraHoursStatus.none)
        if (_extraMessage(attendance) case final message?)
          FitNotice(
            tone: extraHoursTone(attendance.extraStatus),
            title: attendance.extraStatus.label,
            message: message,
          ),
    ];
  }

  static String? _extraMessage(StaffAttendance attendance) => _lines([
    if (attendance.extraStatus == ExtraHoursStatus.pending)
      'An admin decides about this time.',
    if (attendance.extraReason case final reason?) 'Reason: $reason',
  ]);

  static String? _lines(List<String> lines) =>
      lines.isEmpty ? null : lines.join('\n');
}

/// The state of a shift or exception and, once checked in, the arrival and
/// what became of extra time.
class AttendanceChips extends StatelessWidget {
  const AttendanceChips({required this.state, this.attendance, super.key});

  final AttendanceState state;
  final StaffAttendance? attendance;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.xs,
    runSpacing: AppSpacing.xs,
    children: [
      StatusChip(label: state.label, tone: attendanceStateTone(state)),
      if (attendance case final attendance?) ...[
        StatusChip(
          label: attendance.arrival.label,
          tone: attendanceArrivalTone(attendance.arrival),
        ),
        if (attendance.extraStatus != ExtraHoursStatus.none)
          StatusChip(
            label: attendance.extraStatus.label,
            tone: extraHoursTone(attendance.extraStatus),
          ),
      ],
    ],
  );
}

/// The recorded times and the server's exact durations.
class AttendanceFigures extends StatelessWidget {
  const AttendanceFigures(this.attendance, {this.leftEarlySeconds, super.key});

  final StaffAttendance attendance;
  final int? leftEarlySeconds;

  @override
  Widget build(BuildContext context) {
    final checkOut = attendance.checkOutAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitDetailRow(
          label: 'Check-in',
          value: attendanceTime(attendance.checkInAt, attendance.date),
          icon: Icons.login_rounded,
        ),
        if (checkOut != null)
          FitDetailRow(
            label: attendance.finishEnteredByAdmin
                ? 'Check-out, entered by an admin'
                : 'Check-out',
            value: attendanceTime(checkOut, attendance.date),
            icon: Icons.logout_rounded,
          ),
        for (final (label, seconds) in [
          if (attendance.earlySeconds > 0)
            ('Before the start', attendance.earlySeconds),
          if (attendance.lateSeconds > 0)
            ('Arrived late by', attendance.lateSeconds),
          ('Within the scheduled time', attendance.withinShiftSeconds),
          if ((leftEarlySeconds ?? 0) > 0) ('Left early by', leftEarlySeconds),
          if ((attendance.extraSeconds ?? 0) > 0)
            ('Extra time after the end', attendance.extraSeconds),
          ('Total time recorded', attendance.actualSeconds),
        ])
          if (seconds != null)
            FitDetailRow(
              label: label,
              value: formatSeconds(seconds),
              icon: Icons.timer_outlined,
            ),
      ],
    );
  }
}

/// "3:05 PM" in Nepal, with the date when it is not [date], the day of the
/// shift.
String attendanceTime(DateTime instant, DateTime date) {
  final wall = nepalWallClock(instant);
  final time = formatTime(wall);
  return nepalDate(instant) == date
      ? time
      : '$time, ${DateFormat.MMMEd().format(wall)}';
}
