import '../../model/consultations/consultation.dart';
import '../../model/shared/nepal_time.dart';

/// Consultation counts for the dietitian home screen, worked out from the
/// agenda the app already loads. Nothing here reads client health records.
class DietitianAgendaSummary {
  const DietitianAgendaSummary({
    required this.today,
    required this.thisWeekCount,
    required this.nextUpcoming,
  });

  /// Today's (Nepal time) scheduled and completed consultations, earliest
  /// first. Cancelled ones are left out.
  final List<Consultation> today;

  /// Scheduled and completed consultations from Sunday to Saturday of the
  /// current Nepal week.
  final int thisWeekCount;

  /// The next scheduled consultation after now, on any day.
  final Consultation? nextUpcoming;

  /// Today's consultations that are still scheduled.
  List<Consultation> get todayScheduled =>
      today.where((item) => item.isScheduled).toList();
}

DietitianAgendaSummary summarizeDietitianAgenda(
  List<Consultation> consultations,
  DateTime now,
) {
  final active =
      consultations
          .where((item) => item.status != ConsultationStatus.cancelled)
          .toList()
        ..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
  final today = active
      .where((item) => isSameNepalDay(item.scheduledAt, now))
      .toList();

  // Nepal's working week starts on Sunday.
  final local = nepalWallClock(now);
  final startDay = DateTime.utc(
    local.year,
    local.month,
    local.day,
  ).subtract(Duration(days: local.weekday % 7));
  final weekStart = startDay.subtract(nepalTimeOffset);
  final weekEnd = weekStart.add(const Duration(days: 7));
  final thisWeek = active.where(
    (item) =>
        !item.scheduledAt.isBefore(weekStart) &&
        item.scheduledAt.isBefore(weekEnd),
  );

  Consultation? next;
  for (final item in active) {
    if (item.isScheduled && item.scheduledAt.isAfter(now)) {
      next = item;
      break;
    }
  }
  return DietitianAgendaSummary(
    today: today,
    thisWeekCount: thisWeek.length,
    nextUpcoming: next,
  );
}

/// The first name for a greeting, skipping a leading "Dt." title.
String? dietitianFirstName(String fullName) {
  final words = fullName
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty && word.toLowerCase() != 'dt.')
      .toList();
  return words.isEmpty ? null : words.first;
}
