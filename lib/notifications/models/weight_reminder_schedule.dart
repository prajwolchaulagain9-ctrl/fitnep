import '../../shared/nepal_time.dart';

typedef WeightReminderSchedule = ({int everyDays, DateTime firstDueAt});

enum WeightUpdateStatus { upcoming, due, completed, overdue }

typedef WeightUpdatePeriod = ({
  WeightUpdateStatus status,
  DateTime dueAt,
  DateTime nextDueAt,
});

extension WeightReminderCalendar on WeightReminderSchedule {
  DateTime get firstPeriodAt {
    final wall = nepalWallClock(firstDueAt);
    return nepalWallClockToUtc(DateTime.utc(wall.year, wall.month, wall.day));
  }

  WeightUpdatePeriod periodAt(DateTime now, {DateTime? completedPeriod}) {
    final first = firstPeriodAt;
    final offsetDays = now.isBefore(first)
        ? 0
        : now.difference(first).inDays ~/ everyDays * everyDays;
    final offset = Duration(days: offsetDays);
    final dueAt = firstDueAt.add(offset);
    final status = now.isBefore(first)
        ? WeightUpdateStatus.upcoming
        : completedPeriod?.isAtSameMomentAs(first.add(offset)) == true
        ? WeightUpdateStatus.completed
        : isSameNepalDay(now, dueAt)
        ? WeightUpdateStatus.due
        : WeightUpdateStatus.overdue;
    return (
      status: status,
      dueAt: dueAt,
      nextDueAt: switch (status) {
        WeightUpdateStatus.completed ||
        WeightUpdateStatus.overdue => dueAt.add(Duration(days: everyDays)),
        _ => dueAt,
      },
    );
  }
}
