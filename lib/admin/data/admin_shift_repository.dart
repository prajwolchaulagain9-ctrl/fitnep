import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/account.dart';
import '../../account/models/role_permissions.dart';
import '../models/admin_staff_shift.dart';
import '../../staff/models/staff_shift.dart';
import '../../shared/data/authorization_repository.dart';
import '../../staff/data/team_schedule_repository.dart';

/// The staff schedule for admins. The server decides who may use it, checks
/// every rule (duplicates, started and finished shifts) and writes the audit
/// history.
abstract class AdminShiftRepository implements TeamScheduleRepository {
  /// The staff who can be given a shift, by name.
  Future<List<FitNepAccount>> activeStaff();

  /// Adds a shift. Sending the same [requestId] again returns the shift that
  /// was already saved. [confirmSecondShift] is the admin's explicit
  /// confirmation, after the server asked for it, that the person may work a
  /// second shift that day.
  Future<AdminStaffShift> create(
    ShiftDraft draft, {
    required String requestId,
    bool confirmSecondShift = false,
  });

  Future<AdminStaffShift> update(
    AdminStaffShift shift,
    ShiftDraft draft, {
    bool confirmSecondShift = false,
  });

  /// Takes the shift off the schedule. The server keeps its record.
  Future<void> cancel(AdminStaffShift shift);
}

class DefaultAdminShiftRepository implements AdminShiftRepository {
  DefaultAdminShiftRepository(this._authorizationRepository);

  final AuthorizationRepository _authorizationRepository;

  static const _shifts = 'admin/staff-shifts';

  static String _shift(AdminStaffShift shift) =>
      '$_shifts/${Uri.encodeComponent(shift.id)}';

  @override
  Future<TeamScheduleWeek> week(DateTime weekStart) => readScheduleWeek(
    _authorizationRepository,
    _shifts,
    weekStart,
    AdminStaffShift.fromJson,
  );

  @override
  Future<List<FitNepAccount>> activeStaff() async {
    final rows = await _authorizationRepository.all(
      'admin/users',
      'users',
      query: {'role': FitNepRole.staff.name},
    );
    return [
      for (final row in rows)
        if (FitNepAccount.fromJson(row) case final account
            when account.role == FitNepRole.staff && account.isActive)
          account,
    ]..sort(
      (a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
    );
  }

  @override
  Future<AdminStaffShift> create(
    ShiftDraft draft, {
    required String requestId,
    bool confirmSecondShift = false,
  }) => _save('POST', _shifts, {
    ..._fields(draft),
    'request_id': requestId,
    if (confirmSecondShift) 'confirm_second_shift': true,
  });

  @override
  Future<AdminStaffShift> update(
    AdminStaffShift shift,
    ShiftDraft draft, {
    bool confirmSecondShift = false,
  }) => _save('PATCH', _shift(shift), {
    ..._fields(draft),
    'revision': shift.revision,
    if (confirmSecondShift) 'confirm_second_shift': true,
  });

  @override
  Future<void> cancel(AdminStaffShift shift) =>
      _save('POST', '${_shift(shift)}/cancel', {'revision': shift.revision});

  static Map<String, dynamic> _fields(ShiftDraft draft) => {
    'staff_id': draft.staffId,
    'date': calendarDateString(draft.date),
    'shift_type': draft.type.name,
  };

  Future<AdminStaffShift> _save(
    String method,
    String path,
    Map<String, dynamic> data,
  ) async {
    final response = await _authorizationRepository.request(
      path,
      method: method,
      data: data,
    );
    if (response['shift'] case final Map<dynamic, dynamic> shift) {
      return AdminStaffShift.fromJson(Map<String, dynamic>.from(shift));
    }
    throw const FormatException('Invalid staff shift response.');
  }
}

final adminShiftRepositoryProvider = Provider<AdminShiftRepository>(
  (ref) =>
      DefaultAdminShiftRepository(ref.read(authorizationRepositoryProvider)),
);
