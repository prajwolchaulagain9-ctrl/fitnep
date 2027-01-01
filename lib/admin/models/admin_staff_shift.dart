import '../../staff/models/staff_shift.dart';

/// One scheduled shift with what an admin needs to change it
/// (`/admin/staff-shifts`).
class AdminStaffShift extends StaffShift {
  const AdminStaffShift({
    required super.id,
    required super.staffName,
    required super.date,
    required super.type,
    required super.startsAt,
    required super.endsAt,
    required this.staffId,
    required this.staffActive,
    required this.revision,
    required this.canChange,
  }) : super(isOwn: false);

  factory AdminStaffShift.fromJson(Map<String, dynamic> json) {
    // The admin answer has no `is_own`: an admin never works a shift.
    final shift = StaffShift.fromJson({...json, 'is_own': false});
    if (json case {
      'staff_id': final String staffId,
      'staff_active': final bool staffActive,
      'revision': final int revision,
      'can_change': final bool canChange,
    }) {
      return AdminStaffShift(
        id: shift.id,
        staffName: shift.staffName,
        date: shift.date,
        type: shift.type,
        startsAt: shift.startsAt,
        endsAt: shift.endsAt,
        staffId: staffId,
        staffActive: staffActive,
        revision: revision,
        canChange: canChange,
      );
    }
    throw const FormatException('Invalid staff shift.');
  }

  final String staffId;

  /// False when this person can no longer work the shift. Staff do not see
  /// such a shift in the team schedule.
  final bool staffActive;

  /// Sent back with a change, so that it never overwrites a newer one.
  final int revision;

  /// Decided by the server's clock: false from the moment the shift starts.
  final bool canChange;
}

/// What an admin chooses for a shift. The server sets its times.
typedef ShiftDraft = ({String staffId, DateTime date, StaffShiftType type});
