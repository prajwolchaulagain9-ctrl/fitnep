import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/staff/staff_shift.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The seven days of a week, Sunday to Saturday. Tapping a day shows its
/// shifts. The days share the width of the page; with large text they keep a
/// readable width and scroll sideways, starting at the selected day.
class TeamScheduleWeekStrip extends StatefulWidget {
  const TeamScheduleWeekStrip({
    required this.start,
    required this.selected,
    required this.today,
    required this.onSelected,
    this.isMarked,
    this.markLabel,
    super.key,
  });

  final DateTime start;
  final DateTime selected;
  final DateTime today;

  /// The days that get a dot. Null while the week is not loaded.
  final bool Function(DateTime day)? isMarked;

  /// What the dot means, for screen readers: "you have a shift".
  final String? markLabel;
  final ValueChanged<DateTime> onSelected;

  static Key dayKey(DateTime day) =>
      ValueKey('team_schedule_day_${calendarDateString(day)}');

  @override
  State<TeamScheduleWeekStrip> createState() => _TeamScheduleWeekStripState();
}

class _TeamScheduleWeekStripState extends State<TeamScheduleWeekStrip> {
  final _selectedDay = GlobalKey();

  @override
  void initState() {
    super.initState();
    _showSelected();
  }

  @override
  void didUpdateWidget(TeamScheduleWeekStrip old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _showSelected();
  }

  void _showSelected() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final day = _selectedDay.currentContext;
    if (day == null || !day.mounted) return;
    // Only sideways: the page itself stays where it is.
    Scrollable.of(
      day,
      axis: Axis.horizontal,
    ).position.ensureVisible(day.findRenderObject()!, alignment: .5);
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = AppSpacing.xxs;
      final width = math.max(
        (constraints.maxWidth - 6 * gap) / 7,
        MediaQuery.textScalerOf(context).scale(36),
      );
      return SingleChildScrollView(
        key: const Key('team_schedule_week'),
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: gap,
          children: [
            for (var index = 0; index < 7; index++)
              _day(context, widget.start.add(Duration(days: index)), width),
          ],
        ),
      );
    },
  );

  Widget _day(BuildContext context, DateTime day, double width) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = day == widget.selected;
    final today = day == widget.today;
    final marked = widget.isMarked?.call(day) ?? false;
    final foreground = selected ? colors.onPrimary : colors.onSurface;
    return SizedBox(
      key: selected ? _selectedDay : null,
      width: width,
      child: Semantics(
        button: true,
        selected: selected,
        label: [
          DateFormat.MMMMEEEEd().format(day),
          if (today) 'today',
          if (marked) ?widget.markLabel,
        ].join(', '),
        excludeSemantics: true,
        onTap: () => widget.onSelected(day),
        child: Material(
          color: selected ? colors.primary : colors.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.large,
            // The outline marks today, also while another day is selected.
            side: today
                ? BorderSide(color: colors.primary, width: 2)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: TeamScheduleWeekStrip.dayKey(day),
            onTap: () => widget.onSelected(day),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Column(
                spacing: AppSpacing.xxs,
                children: [
                  Text(
                    DateFormat.E().format(day),
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: foreground,
                    ),
                  ),
                  Text(
                    '${day.day}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: foreground,
                    ),
                  ),
                  // Keeps every day equally tall.
                  Visibility.maintain(
                    visible: marked,
                    child: ScheduleDot(onSelected: selected),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks a day in the week strip; the page explains it below the week.
class ScheduleDot extends StatelessWidget {
  const ScheduleDot({this.onSelected = false, super.key});

  final bool onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Icon(
      Icons.circle,
      size: AppSpacing.sm,
      color: onSelected ? colors.onPrimary : colors.primary,
    );
  }
}
