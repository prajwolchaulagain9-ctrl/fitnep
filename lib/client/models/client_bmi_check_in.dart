import '../../notifications/models/weight_reminder_schedule.dart';
import '../../shared/nepal_time.dart';

/// The plan-based schedule and the server-confirmed reading for its current cycle.
class ClientBmiCheckIn {
  const ClientBmiCheckIn({
    required this.firstDueAt,
    required this.everyDays,
    this.heightRequired = false,
    this.reading,
  });

  static ClientBmiCheckIn? fromJson(Map<String, dynamic> json) {
    final schedule = json['schedule'];
    final current = json['current_check_in'];
    if (json.containsKey('schedule') && schedule == null && current == null) {
      return null;
    }
    if (schedule
        case {'first_due_date': final String day, 'every_days': final int days}
        when days >= 1 && days <= 365) {
      final firstDueAt = _nepalDate(day);
      if (firstDueAt != null) {
        return ClientBmiCheckIn(
          firstDueAt: firstDueAt,
          everyDays: days,
          heightRequired: json['height_required'] == true,
          reading: current == null ? null : _readCheckIn(current),
        );
      }
    }
    throw const FormatException('Invalid BMI check-in schedule.');
  }

  static ({DateTime cycleStart, DateTime recordedAt, double bmi}) _readCheckIn(
    Object current,
  ) {
    if (current case {
      'cycle_start_date': final String date,
      'recorded_at': final String instant,
      'bmi': final num bmi,
    }) {
      final cycleStart = _nepalDate(date);
      final recordedAt = DateTime.tryParse(instant);
      if (cycleStart != null &&
          recordedAt != null &&
          !recordedAt.isBefore(cycleStart) &&
          bmi.isFinite &&
          bmi > 0) {
        return (
          cycleStart: cycleStart,
          recordedAt: recordedAt,
          bmi: bmi.toDouble(),
        );
      }
    }
    throw const FormatException('Invalid BMI check-in reading.');
  }

  final DateTime firstDueAt;
  final int everyDays;
  final bool heightRequired;
  final ({DateTime cycleStart, DateTime recordedAt, double bmi})? reading;

  WeightUpdatePeriod periodAt(DateTime now) => (
    firstDueAt: firstDueAt,
    everyDays: everyDays,
  ).periodAt(now, completedPeriod: reading?.cycleStart);

  bool isDueAt(DateTime now) => switch (periodAt(now).status) {
    WeightUpdateStatus.due || WeightUpdateStatus.overdue => true,
    WeightUpdateStatus.upcoming || WeightUpdateStatus.completed => false,
  };
}

DateTime? _nepalDate(Object? value) {
  if (value is! String || value.length != 10) return null;
  final wall = DateTime.tryParse('${value}T00:00:00Z');
  return wall != null && wall.toIso8601String().startsWith('${value}T')
      ? nepalWallClockToUtc(wall)
      : null;
}
