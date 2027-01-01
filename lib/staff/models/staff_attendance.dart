import '../../shared/nepal_time.dart';
import 'staff_shift.dart';

/// Where a shift or exception stands, by the server's clock.
enum AttendanceState {
  upcoming('upcoming', 'Upcoming'),
  checkInOpen('check_in_open', 'Check-in open'),
  notCheckedIn('not_checked_in', 'Not checked in'),
  checkedIn('checked_in', 'Checked in'),
  missingCheckout('missing_checkout', 'Missing checkout'),
  checkedOut('checked_out', 'Checked out'),
  finishUnverified('finish_unverified', 'Finish not verified');

  const AttendanceState(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

enum AttendanceArrival {
  early('early', 'Early'),
  onTime('on_time', 'On time'),
  late('late', 'Late');

  const AttendanceArrival(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

/// What happened to the time worked after the scheduled end.
enum ExtraHoursStatus {
  none('none', 'No extra time'),
  pending('pending', 'Extra time pending'),
  approved('approved', 'Extra time approved'),
  rejected('rejected', 'Extra time not approved');

  const ExtraHoursStatus(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

/// One check-in with its check-out, as the staff member may see it
/// (`GET /staff/attendance`).
///
/// Every figure is the server's own, in whole seconds; the app never works one
/// out. Only the fields below are read from an answer, so nothing meant for
/// admins (internal notes, who decided) could ever reach a screen.
class StaffAttendance {
  const StaffAttendance({
    required this.id,
    required this.date,
    required this.shiftType,
    required this.startsAt,
    required this.endsAt,
    required this.checkInAt,
    required this.checkOutAt,
    required this.finishEnteredByAdmin,
    required this.arrival,
    required this.earlySeconds,
    required this.lateSeconds,
    required this.actualSeconds,
    required this.withinShiftSeconds,
    required this.extraSeconds,
    required this.extraStatus,
    required this.extraReason,
    required this.isResolved,
    required this.resolutionReason,
    required this.state,
    required this.canCheckOut,
    required this.selfCheckOutUntil,
  });

  factory StaffAttendance.fromJson(Map<String, dynamic> json) {
    final arrival = AttendanceArrival.values.where(
      (value) => value.apiValue == json['arrival'],
    );
    final extra = json['extra_hours'];
    final resolution = json['resolution'];
    if (json
        case {
          'id': final String id,
          'date': final String date,
          'early_seconds': final int earlySeconds,
          'late_seconds': final int lateSeconds,
          'can_check_out': final bool canCheckOut,
          'actual_seconds': final int? actualSeconds,
          'within_shift_seconds': final int? withinShiftSeconds,
          'extra_seconds': final int? extraSeconds,
        }
        when arrival.isNotEmpty &&
            extra is Map &&
            (resolution == null || resolution is Map)) {
      final extraStatus = ExtraHoursStatus.values.where(
        (value) => value.apiValue == extra['status'],
      );
      if (extraStatus.isNotEmpty) {
        return StaffAttendance(
          id: id,
          date: parseCalendarDate(date),
          shiftType: _shiftType(json['shift_type']),
          startsAt: attendanceInstant(json['scheduled_starts_at']),
          endsAt: attendanceInstant(json['scheduled_ends_at']),
          checkInAt: attendanceInstant(json['check_in_at']),
          checkOutAt: json['check_out_at'] == null
              ? null
              : attendanceInstant(json['check_out_at']),
          finishEnteredByAdmin: json['check_out_source'] == 'admin',
          arrival: arrival.first,
          earlySeconds: earlySeconds,
          lateSeconds: lateSeconds,
          actualSeconds: actualSeconds,
          withinShiftSeconds: withinShiftSeconds,
          extraSeconds: extraSeconds,
          extraStatus: extraStatus.first,
          extraReason: attendanceText(extra['staff_reason']),
          isResolved: resolution != null,
          resolutionReason: attendanceText(
            (resolution as Map?)?['staff_reason'],
          ),
          state: _state(json['state']),
          canCheckOut: canCheckOut,
          selfCheckOutUntil: attendanceInstant(json['self_check_out_until']),
        );
      }
    }
    throw const FormatException('Invalid attendance.');
  }

  final String id;

  /// The Nepal date on which the shift or exception starts.
  final DateTime date;

  /// Null for an exception.
  final StaffShiftType? shiftType;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime checkInAt;

  /// Null while checked in, and when the finish could not be verified.
  final DateTime? checkOutAt;
  final bool finishEnteredByAdmin;
  final AttendanceArrival arrival;
  final int earlySeconds;
  final int lateSeconds;

  /// Null until there is a finish time.
  final int? actualSeconds;
  final int? withinShiftSeconds;
  final int? extraSeconds;
  final ExtraHoursStatus extraStatus;

  /// Written by an admin for this staff member, like [resolutionReason].
  final String? extraReason;

  /// An admin settled a missing checkout.
  final bool isResolved;
  final String? resolutionReason;
  final AttendanceState state;
  final bool canCheckOut;
  final DateTime selfCheckOutUntil;

  bool get isOpen =>
      state == AttendanceState.checkedIn ||
      state == AttendanceState.missingCheckout;
}

/// One of the signed-in person's own shifts, or an exception an admin approved
/// for them, with its attendance.
class AttendanceItem {
  const AttendanceItem({
    required this.attendanceId,
    required this.shiftId,
    required this.exceptionId,
    required this.date,
    required this.shiftType,
    required this.startsAt,
    required this.endsAt,
    required this.checkInOpensAt,
    required this.state,
    required this.canCheckIn,
    this.exceptionReason,
    this.attendance,
  });

  factory AttendanceItem.fromJson(Map<String, dynamic> json) {
    if (json
        case {
          'attendance_id': final String attendanceId,
          'shift_id': final String? shiftId,
          'exception_id': final String? exceptionId,
          'date': final String date,
          'can_check_in': final bool canCheckIn,
          'attendance': final Map<dynamic, dynamic>? attendance,
        }
        when (shiftId == null) != (exceptionId == null)) {
      return AttendanceItem(
        attendanceId: attendanceId,
        shiftId: shiftId,
        exceptionId: exceptionId,
        date: parseCalendarDate(date),
        shiftType: _shiftType(json['shift_type']),
        startsAt: attendanceInstant(json['starts_at']),
        endsAt: attendanceInstant(json['ends_at']),
        checkInOpensAt: attendanceInstant(json['check_in_opens_at']),
        state: _state(json['state']),
        canCheckIn: canCheckIn,
        exceptionReason: attendanceText(json['staff_reason']),
        attendance: attendance == null
            ? null
            : StaffAttendance.fromJson(Map<String, dynamic>.from(attendance)),
      );
    }
    throw const FormatException('Invalid attendance item.');
  }

  /// An open attendance whose shift is outside the period that was read.
  factory AttendanceItem.fromAttendance(StaffAttendance attendance) =>
      AttendanceItem(
        attendanceId: attendance.id,
        shiftId: null,
        exceptionId: null,
        date: attendance.date,
        shiftType: attendance.shiftType,
        startsAt: attendance.startsAt,
        endsAt: attendance.endsAt,
        checkInOpensAt: attendance.startsAt,
        state: attendance.state,
        canCheckIn: false,
        attendance: attendance,
      );

  final String attendanceId;
  final String? shiftId;
  final String? exceptionId;
  final DateTime date;

  /// Null for an exception.
  final StaffShiftType? shiftType;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime checkInOpensAt;
  final AttendanceState state;

  /// Decided by the server.
  final bool canCheckIn;

  /// Why the exception was approved, as an admin wrote it for this person.
  final String? exceptionReason;
  final StaffAttendance? attendance;

  bool get canCheckOut => attendance?.canCheckOut ?? false;

  /// "Morning shift", or "Approved exception": work without a shift.
  String get title =>
      shiftType == null ? 'Approved exception' : '${shiftType!.label} shift';

  AttendanceItem _with({StaffAttendance? attendance}) => AttendanceItem(
    attendanceId: attendanceId,
    shiftId: shiftId,
    exceptionId: exceptionId,
    date: date,
    shiftType: shiftType,
    startsAt: startsAt,
    endsAt: endsAt,
    checkInOpensAt: checkInOpensAt,
    state: attendance?.state ?? state,
    canCheckIn: false,
    exceptionReason: exceptionReason,
    attendance: attendance ?? this.attendance,
  );
}

/// The signed-in person's own attendance between two dates.
class AttendancePeriod {
  AttendancePeriod({
    required this.now,
    required Iterable<AttendanceItem> items,
    this.openAttendance,
  }) : items = [...items]..sort((a, b) => a.startsAt.compareTo(b.startsAt));

  factory AttendancePeriod.fromJson(Map<String, dynamic> json) {
    if (json case {
      'now': final Object now,
      'open_attendance': final Map<dynamic, dynamic>? open,
      'items': final List<dynamic> items,
    }) {
      return AttendancePeriod(
        now: attendanceInstant(now),
        openAttendance: open == null
            ? null
            : StaffAttendance.fromJson(Map<String, dynamic>.from(open)),
        items: [
          for (final item in items)
            AttendanceItem.fromJson(Map<String, dynamic>.from(item as Map)),
        ],
      );
    }
    throw const FormatException('Invalid attendance response.');
  }

  /// The server's clock when it answered.
  final DateTime now;
  final List<AttendanceItem> items;

  /// The attendance still waiting for a check-out, whatever its date.
  final StaffAttendance? openAttendance;

  /// What matters today: an open attendance, today's shifts and exceptions, and
  /// one from the evening before while it runs or once it ended today.
  List<AttendanceItem> get today {
    final date = nepalDate(now);
    final open = openAttendance;
    return [
      if (open != null && !items.any((item) => item.attendanceId == open.id))
        AttendanceItem.fromAttendance(open),
      for (final item in items)
        if (item.date == date ||
            item.attendanceId == open?.id ||
            (item.date.isBefore(date) && _reaches(item, date)))
          item,
    ];
  }

  bool _reaches(AttendanceItem item, DateTime date) {
    final finish = item.attendance?.checkOutAt;
    return item.attendance == null
        ? item.endsAt.isAfter(now)
        : finish != null && nepalDate(finish) == date;
  }

  /// The one to show where there is room for a single shift, or null when
  /// nothing is scheduled today.
  AttendanceItem? get mainToday {
    final date = nepalDate(now);
    final candidates = [
      for (final item in today)
        if (item.date == date ||
            item.endsAt.isAfter(now) ||
            item.state == AttendanceState.checkedIn)
          item,
    ];
    for (final test in <bool Function(AttendanceItem)>[
      (item) => item.attendance?.isOpen ?? false,
      (item) => item.state == AttendanceState.checkInOpen,
      (item) => item.state == AttendanceState.upcoming,
    ]) {
      for (final item in candidates) {
        if (test(item)) return item;
      }
    }
    return candidates.lastOrNull;
  }

  /// The first shift or exception after today in this period.
  AttendanceItem? get next {
    final date = nepalDate(now);
    for (final item in items) {
      if (item.date.isAfter(date)) return item;
    }
    return null;
  }

  /// When something here changes by itself: check-in opens or closes, a
  /// check-out becomes a missing one, or a new day starts in Nepal.
  DateTime get nextChange {
    final open = openAttendance;
    final moments = [
      nepalWallClockToUtc(nepalDate(now).add(const Duration(days: 1))),
      for (final item in items)
        if (item.attendance == null) ...[item.checkInOpensAt, item.endsAt],
      if (open != null) open.selfCheckOutUntil,
    ].where((moment) => moment.isAfter(now));
    return moments.reduce((a, b) => a.isBefore(b) ? a : b);
  }

  AttendanceItem? itemFor(String attendanceId) {
    for (final item in items) {
      if (item.attendanceId == attendanceId) return item;
    }
    return null;
  }

  /// This period with a check-in or check-out the server just confirmed. Until
  /// it is read again, nothing else can be checked in to.
  AttendancePeriod withAttendance(StaffAttendance saved) => AttendancePeriod(
    now: now,
    openAttendance: saved.isOpen ? saved : null,
    items: [
      for (final item in items)
        item._with(attendance: item.attendanceId == saved.id ? saved : null),
    ],
  );
}

AttendanceState _state(Object? value) => AttendanceState.values.firstWhere(
  (state) => state.apiValue == value,
  orElse: () => throw const FormatException('Invalid attendance state.'),
);

StaffShiftType? _shiftType(Object? value) {
  if (value == null) return null;
  return StaffShiftType.values.asNameMap()[value] ??
      (throw const FormatException('Invalid shift type.'));
}

/// A written text, or null when there is none.
String? attendanceText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

/// A server time; refused without a time zone.
DateTime attendanceInstant(Object? value) {
  final instant = value is String ? DateTime.tryParse(value) : null;
  // A time without a zone would be read in the phone's own time zone.
  if (instant == null || !instant.isUtc) {
    throw const FormatException('Invalid attendance time.');
  }
  return instant;
}

ExtraHoursStatus attendanceExtraStatus(Object? value) =>
    ExtraHoursStatus.values.firstWhere(
      (status) => status.apiValue == value,
      orElse: () => throw const FormatException('Invalid extra time status.'),
    );
