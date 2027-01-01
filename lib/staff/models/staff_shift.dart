import '../../shared/nepal_time.dart';

/// The three official shifts, in the order of the day. Times are Nepal time.
/// Nobody is scheduled from 6:00 to 7:00 AM, between night and morning.
enum StaffShiftType {
  morning('Morning', startHour: 7, hours: 8),
  evening('Evening', startHour: 15, hours: 7),
  night('Night', startHour: 22, hours: 8);

  const StaffShiftType(
    this.label, {
    required this.startHour,
    required this.hours,
  });

  final String label;
  final int startHour;
  final int hours;

  /// The official start and end on [date], as Nepal wall-clock times.
  ({DateTime start, DateTime end}) officialTimes(DateTime date) {
    final start = date.add(Duration(hours: startHour));
    return (start: start, end: start.add(Duration(hours: hours)));
  }
}

/// One person's shift in the team schedule (`GET /staff/shifts`).
class StaffShift {
  const StaffShift({
    required this.id,
    required this.staffName,
    required this.isOwn,
    required this.date,
    required this.type,
    required this.startsAt,
    required this.endsAt,
  });

  factory StaffShift.fromJson(Map<String, dynamic> json) {
    final startsAt = _instant(json['starts_at']);
    final endsAt = _instant(json['ends_at']);
    final type = StaffShiftType.values.asNameMap()[json['shift_type']];
    if (json
        case {
          'id': final String id,
          'staff_name': final String staffName,
          'is_own': final bool isOwn,
          'date': final String date,
        }
        when type != null && startsAt.isBefore(endsAt)) {
      return StaffShift(
        id: id,
        staffName: staffName,
        isOwn: isOwn,
        date: parseCalendarDate(date),
        type: type,
        startsAt: startsAt,
        endsAt: endsAt,
      );
    }
    throw const FormatException('Invalid staff shift.');
  }

  final String id;
  final String staffName;

  /// True for the signed-in staff member's own shift, decided by the server.
  final bool isOwn;

  /// The Nepal date on which the shift starts. A night shift keeps this date
  /// after midnight.
  final DateTime date;
  final StaffShiftType type;

  /// UTC instants. Show [nepalStart] and [nepalEnd].
  final DateTime startsAt;
  final DateTime endsAt;

  DateTime get nepalStart => nepalWallClock(startsAt);
  DateTime get nepalEnd => nepalWallClock(endsAt);

  /// True when the shift started before [day] and still runs into it.
  bool continuesInto(DateTime day) =>
      date.isBefore(day) && nepalEnd.isAfter(day);
}

/// A calendar date as midnight UTC, so adding days never meets a clock change.
DateTime parseCalendarDate(String value) {
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null || calendarDateString(date) != value) {
    throw const FormatException('Invalid calendar date.');
  }
  return date;
}

/// "2027-01-31", as the API writes dates.
String calendarDateString(DateTime date) =>
    date.toIso8601String().substring(0, 10);

/// The Nepal calendar date at [instant].
DateTime nepalDate(DateTime instant) {
  final wall = nepalWallClock(instant);
  return DateTime.utc(wall.year, wall.month, wall.day);
}

/// The Sunday that starts the week of [date], as in the dietitian agenda.
DateTime weekStartOf(DateTime date) =>
    date.subtract(Duration(days: date.weekday % 7));

/// One week of the team schedule, Sunday to Saturday.
class TeamScheduleWeek {
  TeamScheduleWeek(this.start, Iterable<StaffShift> shifts)
    : _shifts = {for (final shift in shifts) shift.id: shift}.values.toList();

  final DateTime start;

  /// Includes the day before [start], for a night shift that runs into it.
  final List<StaffShift> _shifts;

  List<DateTime> get days => [
    for (var day = 0; day < 7; day++) start.add(Duration(days: day)),
  ];

  /// The shifts that start on [day].
  List<StaffShift> startingOn(DateTime day, [StaffShiftType? type]) => [
    for (final shift in _shifts)
      if (shift.date == day && (type == null || shift.type == type)) shift,
  ];

  /// Shifts from the evening before that are still running on [day].
  List<StaffShift> continuingInto(DateTime day) => [
    for (final shift in _shifts)
      if (shift.continuesInto(day)) shift,
  ];

  bool hasOwnShiftOn(DateTime day) =>
      startingOn(day).any((shift) => shift.isOwn);

  /// The signed-in person's shifts that start this week.
  int get ownShiftCount =>
      days.expand(startingOn).where((shift) => shift.isOwn).length;

  /// Everyone's shifts that start this week.
  int get shiftCount => days.expand(startingOn).length;

  /// Nothing to show on any day of the week.
  bool get isEmpty =>
      days.every((day) => startingOn(day).isEmpty) &&
      continuingInto(start).isEmpty;
}

DateTime _instant(Object? value) {
  final instant = value is String ? DateTime.tryParse(value) : null;
  // A time without a zone would be read in the phone's own time zone.
  if (instant == null || !instant.isUtc) {
    throw const FormatException('Invalid shift time.');
  }
  return instant;
}
