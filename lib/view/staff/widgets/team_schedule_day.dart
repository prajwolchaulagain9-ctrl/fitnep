import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/staff/staff_shift.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// One day of the team schedule, in the order of the day: the night shift
/// still running from the evening before, the hour without a shift, then
/// Morning, Evening and Night.
class TeamScheduleDay extends StatelessWidget {
  const TeamScheduleDay({
    required this.week,
    required this.day,
    this.gapMessage =
        'No shift covers this hour. Coverage arrangement managed by Admin.',
    this.tileBuilder = _readOnlyTile,
    super.key,
  });

  final TeamScheduleWeek week;
  final DateTime day;
  final String gapMessage;

  /// One person in a shift. By default only the name and "Your shift".
  final Widget Function(StaffShift shift) tileBuilder;

  static Key shiftKey(StaffShiftType type) =>
      ValueKey('team_schedule_${type.name}');
  static const continuingKey = Key('team_schedule_continuing');
  static const gapKey = Key('team_schedule_gap');
  static const emptyKey = Key('team_schedule_empty');

  @override
  Widget build(BuildContext context) {
    final continuing = week.continuingInto(day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        if (continuing.isNotEmpty)
          _ShiftCard(
            key: continuingKey,
            icon: Icons.bedtime_outlined,
            title: 'Night shift, continuing',
            subtitle:
                'Started ${DateFormat.MMMEd().format(continuing.first.date)} '
                'at ${formatTime(continuing.first.nepalStart)} · '
                'Ends ${formatTime(continuing.first.nepalEnd)}',
            shifts: continuing,
            tileBuilder: tileBuilder,
          ),
        FitNotice(
          key: gapKey,
          tone: FitTone.warning,
          icon: Icons.schedule_rounded,
          title: 'Coverage gap, 6:00 AM – 7:00 AM',
          message: gapMessage,
        ),
        if (week.isEmpty)
          const FitEmptyState(
            key: emptyKey,
            icon: Icons.event_busy_outlined,
            title: 'No shifts this week',
            message: 'Nobody is scheduled for this week yet.',
          )
        else
          for (final type in StaffShiftType.values) _official(type),
      ],
    );
  }

  Widget _official(StaffShiftType type) {
    final shifts = week.startingOn(day, type);
    final official = type.officialTimes(day);
    final start = shifts.firstOrNull?.nepalStart ?? official.start;
    final end = shifts.firstOrNull?.nepalEnd ?? official.end;
    return _ShiftCard(
      key: shiftKey(type),
      icon: switch (type) {
        StaffShiftType.morning => Icons.wb_sunny_outlined,
        StaffShiftType.evening => Icons.wb_twilight_rounded,
        StaffShiftType.night => Icons.bedtime_outlined,
      },
      title: type.label,
      subtitle: shiftHours(start, end),
      shifts: shifts,
      tileBuilder: tileBuilder,
    );
  }
}

/// "7:00 AM – 3:00 PM", or "10:00 PM – 6:00 AM the next day".
String shiftHours(DateTime start, DateTime end) =>
    '${formatTime(start)} – ${formatTime(end)}'
    '${end.day == start.day ? '' : ' the next day'}';

Widget _readOnlyTile(StaffShift shift) => FitPanelTile(
  key: ValueKey('team_schedule_shift_${shift.id}'),
  leading: FitAvatar(name: shift.staffName),
  title: shift.staffName,
  details: [
    if (shift.isOwn)
      const Padding(
        padding: EdgeInsets.only(top: AppSpacing.xxs),
        child: StatusChip(label: 'Your shift', icon: Icons.person_rounded),
      ),
  ],
);

class _ShiftCard extends StatelessWidget {
  const _ShiftCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.shifts,
    required this.tileBuilder,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<StaffShift> shifts;
  final Widget Function(StaffShift shift) tileBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          Row(
            spacing: AppSpacing.md,
            children: [
              IconBadge(icon: icon),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (shifts.isEmpty)
            Text(
              'Nobody is scheduled.',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          for (final shift in shifts) tileBuilder(shift),
        ],
      ),
    );
  }
}
