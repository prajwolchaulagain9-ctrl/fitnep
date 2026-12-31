import '../../staff/models/staff_attendance.dart';
import '../../staff/models/staff_shift.dart';

/// Why something was decided, in the two texts an admin writes: one the staff
/// member reads, and a note only admins may ever see.
class AdminReasons {
  const AdminReasons({this.staffReason, this.internalNote});

  factory AdminReasons.fromJson(Map<dynamic, dynamic> json) => AdminReasons(
    staffReason: attendanceText(json['staff_reason']),
    internalNote: attendanceText(json['internal_note']),
  );

  final String? staffReason;
  final String? internalNote;

  bool get isEmpty => staffReason == null && internalNote == null;
}

/// What an admin decided, when and by whom. [byName] is null when the server
/// no longer knows a name.
class AdminDecision {
  const AdminDecision({required this.at, required this.reasons, this.byName});

  final DateTime at;
  final AdminReasons reasons;
  final String? byName;
}

/// One attendance record with what only admins may see
/// (`/admin/staff-attendance`). Never used on a staff screen.
class AdminAttendance {
  const AdminAttendance({
    required this.record,
    required this.staffId,
    required this.exceptionId,
    required this.revision,
    required this.canResolve,
    required this.canDecideExtraHours,
    this.leftEarlySeconds,
    this.extraDecision,
    this.resolution,
  });

  factory AdminAttendance.fromJson(Map<String, dynamic> json) {
    final record = StaffAttendance.fromJson(json);
    if (json case {
      'staff_id': final String staffId,
      'exception_id': final String? exceptionId,
      'revision': final int revision,
      'left_early_seconds': final int? leftEarlySeconds,
      'can_resolve': final bool canResolve,
      'can_decide_extra_hours': final bool canDecide,
      'extra_hours': final Map<dynamic, dynamic> extra,
      'resolution': final Map<dynamic, dynamic>? resolution,
    }) {
      return AdminAttendance(
        record: record,
        staffId: staffId,
        exceptionId: exceptionId,
        revision: revision,
        leftEarlySeconds: leftEarlySeconds,
        canResolve: canResolve,
        canDecideExtraHours: canDecide,
        extraDecision: extra['decided_at'] == null
            ? null
            : AdminDecision(
                at: attendanceInstant(extra['decided_at']),
                byName: attendanceText(extra['decided_by_name']),
                reasons: AdminReasons.fromJson(extra),
              ),
        resolution: resolution == null
            ? null
            : AdminDecision(
                at: attendanceInstant(resolution['at']),
                byName: attendanceText(resolution['by_name']),
                reasons: AdminReasons.fromJson(resolution),
              ),
      );
    }
    throw const FormatException('Invalid admin attendance.');
  }

  /// Times, durations and states, exactly as the staff member sees them.
  final StaffAttendance record;
  final String staffId;
  final String? exceptionId;

  /// Sent with a decision, so one made on outdated values is refused.
  final int revision;
  final int? leftEarlySeconds;

  /// Both decided by the server.
  final bool canResolve;
  final bool canDecideExtraHours;
  final AdminDecision? extraDecision;
  final AdminDecision? resolution;
}

/// A record together with whose it is.
class AdminAttendanceEntry {
  const AdminAttendanceEntry({
    required this.item,
    required this.staffId,
    required this.staffName,
    required this.staffActive,
    this.internalNote,
    this.attendance,
  });

  /// A row of the overview: a shift or exception, with or without attendance.
  factory AdminAttendanceEntry.fromJson(Map<String, dynamic> json) {
    final attendance = json['attendance'];
    // The admin answer has no `can_check_in`: an admin never checks in.
    return _entry(
      json,
      AttendanceItem.fromJson({...json, 'can_check_in': false}),
      attendance is Map
          ? AdminAttendance.fromJson(Map<String, dynamic>.from(attendance))
          : null,
      note: attendanceText(json['internal_note']),
    );
  }

  /// A record on its own, as the review list and the history return it.
  factory AdminAttendanceEntry.fromRecord(Map<String, dynamic> json) {
    final attendance = AdminAttendance.fromJson(json);
    return _entry(
      json,
      AttendanceItem.fromAttendance(attendance.record),
      attendance,
    );
  }

  static AdminAttendanceEntry _entry(
    Map<String, dynamic> json,
    AttendanceItem item,
    AdminAttendance? attendance, {
    String? note,
  }) {
    if (json case {
      'staff_id': final String staffId,
      'staff_name': final String staffName,
      'staff_active': final bool staffActive,
    }) {
      return AdminAttendanceEntry(
        item: item,
        staffId: staffId,
        staffName: staffName,
        staffActive: staffActive,
        internalNote: note,
        attendance: attendance,
      );
    }
    throw const FormatException('Invalid attendance staff member.');
  }

  final AttendanceItem item;
  final String staffId;
  final String staffName;
  final bool staffActive;

  /// The admin-only note of an approved exception.
  final String? internalNote;
  final AdminAttendance? attendance;
}

/// What waits for an admin now, whatever its date.
class AttendanceReview {
  const AttendanceReview({
    required this.missingCheckouts,
    required this.extraHours,
  });

  factory AttendanceReview.fromJson(Map<String, dynamic> json) {
    if (json case {
      'missing_checkouts': final List<dynamic> missing,
      'extra_hours_pending': final List<dynamic> extra,
    }) {
      return AttendanceReview(
        missingCheckouts: _rows(missing, AdminAttendanceEntry.fromRecord),
        extraHours: _rows(extra, AdminAttendanceEntry.fromRecord),
      );
    }
    throw const FormatException('Invalid attendance review.');
  }

  final List<AdminAttendanceEntry> missingCheckouts;
  final List<AdminAttendanceEntry> extraHours;

  bool get isEmpty => missingCheckouts.isEmpty && extraHours.isEmpty;
}

/// The values one change left behind. A change stores only what it touched:
/// [has] tells an untouched value from an empty one.
class AttendanceValues {
  const AttendanceValues._(this._json, this.checkOutAt, this.extraStatus);

  factory AttendanceValues.fromJson(Map<String, dynamic> json) {
    final extra = json['extra_hours'];
    for (final key in [
      'early_seconds',
      'actual_seconds',
      'within_shift_seconds',
      'extra_seconds',
      'left_early_seconds',
    ]) {
      if (json[key] is! int?) {
        throw const FormatException('Invalid attendance history.');
      }
    }
    return AttendanceValues._(
      json,
      json['check_out_at'] == null
          ? null
          : attendanceInstant(json['check_out_at']),
      extra is Map ? attendanceExtraStatus(extra['status']) : null,
    );
  }

  final Map<String, dynamic> _json;
  final DateTime? checkOutAt;
  final ExtraHoursStatus? extraStatus;

  bool has(String key) => _json.containsKey(key);
  int? seconds(String key) => _json[key] as int?;
  bool get finishUnverified => _json['finish_unverified'] == true;
}

/// One saved change to a record.
class AttendanceHistoryEntry {
  const AttendanceHistoryEntry({
    required this.revision,
    required this.action,
    required this.at,
    required this.actorId,
    required this.actorName,
    required this.actorIsAdmin,
    required this.reasons,
    this.before,
    this.after,
  });

  factory AttendanceHistoryEntry.fromJson(Map<String, dynamic> json) {
    if (json case {
      'revision': final int revision,
      'action': final String action,
      'actor_id': final String actorId,
      'actor_role': final String actorRole,
      'before': final Map<dynamic, dynamic>? before,
      'after': final Map<dynamic, dynamic>? after,
    }) {
      AttendanceValues? values(Map<dynamic, dynamic>? json) => json == null
          ? null
          : AttendanceValues.fromJson(Map<String, dynamic>.from(json));
      return AttendanceHistoryEntry(
        revision: revision,
        action: action,
        at: attendanceInstant(json['at']),
        actorId: actorId,
        actorName: attendanceText(json['actor_name']),
        actorIsAdmin: actorRole == 'admin',
        reasons: AdminReasons.fromJson(json),
        before: values(before),
        after: values(after),
      );
    }
    throw const FormatException('Invalid attendance history.');
  }

  final int revision;

  /// The server's name for the change, such as `checkout_resolved`.
  final String action;
  final DateTime at;
  final String actorId;
  final String? actorName;
  final bool actorIsAdmin;
  final AdminReasons reasons;
  final AttendanceValues? before;
  final AttendanceValues? after;
}

/// A record with every change made to it, oldest first.
class AttendanceRecordHistory {
  const AttendanceRecordHistory({required this.entry, required this.history});

  factory AttendanceRecordHistory.fromJson(Map<String, dynamic> json) {
    if (json case {
      'attendance': final Map<dynamic, dynamic> attendance,
      'history': final List<dynamic> history,
    }) {
      return AttendanceRecordHistory(
        entry: AdminAttendanceEntry.fromRecord(
          Map<String, dynamic>.from(attendance),
        ),
        history: _rows(history, AttendanceHistoryEntry.fromJson),
      );
    }
    throw const FormatException('Invalid attendance history.');
  }

  final AdminAttendanceEntry entry;
  final List<AttendanceHistoryEntry> history;

  AdminAttendance get attendance => entry.attendance!;

  /// False when a change was saved but the history could not be read again.
  bool get isHistoryCurrent =>
      history.lastOrNull?.revision == attendance.revision;
}

enum AttendanceExceptionStatus {
  approved('Approved'),
  used('Used'),
  revoked('Revoked');

  const AttendanceExceptionStatus(this.label);

  final String label;
}

/// Work without a scheduled shift that an admin approved beforehand.
class AttendanceException {
  const AttendanceException({
    required this.id,
    required this.staffName,
    required this.staffActive,
    required this.date,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    required this.reasons,
    required this.revision,
    required this.canRevoke,
    this.attendanceId,
    this.createdByName,
    this.revokedByName,
  });

  factory AttendanceException.fromJson(Map<String, dynamic> json) {
    final status = AttendanceExceptionStatus.values.asNameMap()[json['status']];
    if (json
        case {
          'id': final String id,
          'staff_name': final String staffName,
          'staff_active': final bool staffActive,
          'date': final String date,
          'attendance_id': final String? attendanceId,
          'revision': final int revision,
          'can_revoke': final bool canRevoke,
        }
        when status != null) {
      return AttendanceException(
        id: id,
        staffName: staffName,
        staffActive: staffActive,
        date: parseCalendarDate(date),
        startsAt: attendanceInstant(json['starts_at']),
        endsAt: attendanceInstant(json['ends_at']),
        status: status,
        reasons: AdminReasons.fromJson(json),
        attendanceId: attendanceId,
        createdByName: attendanceText(json['created_by_name']),
        revokedByName: attendanceText(json['revoked_by_name']),
        revision: revision,
        canRevoke: canRevoke,
      );
    }
    throw const FormatException('Invalid attendance exception.');
  }

  final String id;
  final String staffName;
  final bool staffActive;
  final DateTime date;
  final DateTime startsAt;
  final DateTime endsAt;
  final AttendanceExceptionStatus status;
  final AdminReasons reasons;
  final String? attendanceId;
  final String? createdByName;
  final String? revokedByName;
  final int revision;

  /// Decided by the server: false once used or revoked.
  final bool canRevoke;
}

/// What the exception form sends. The times are instants.
typedef ExceptionDraft = ({
  String staffId,
  DateTime startsAt,
  DateTime endsAt,
  String staffReason,
  String? internalNote,
});

List<T> _rows<T>(List<dynamic> rows, T Function(Map<String, dynamic>) read) => [
  for (final row in rows) read(Map<String, dynamic>.from(row as Map)),
];
