import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/model/staff/staff_shift.dart';

/// One shift as `GET /staff/shifts` returns it, at the official times.
Map<String, dynamic> teamShiftJson(
  String id,
  String name,
  DateTime date,
  String type, {
  bool own = false,
}) {
  final times = StaffShiftType.values.byName(type).officialTimes(date);
  return {
    'id': id,
    'staff_name': name,
    'is_own': own,
    'date': calendarDateString(date),
    'shift_type': type,
    'starts_at': nepalWallClockToUtc(times.start).toIso8601String(),
    'ends_at': nepalWallClockToUtc(times.end).toIso8601String(),
  };
}
