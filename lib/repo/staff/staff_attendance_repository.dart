import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/staff/staff_attendance.dart';
import '../../model/staff/staff_shift.dart';
import '../authorization/authorization_repository.dart';

/// The signed-in staff member's own attendance. The server knows whose it is
/// from the sign-in, uses its own clock for every time and decides every rule.
abstract class StaffAttendanceRepository {
  /// Shifts and exceptions that start from [from] to [to], both included.
  Future<AttendancePeriod> period(DateTime from, DateTime to);

  /// Sending the same check-in or check-out again returns the saved one.
  Future<StaffAttendance> checkIn(AttendanceItem item);
  Future<StaffAttendance> checkOut(StaffAttendance attendance);
}

class DefaultStaffAttendanceRepository implements StaffAttendanceRepository {
  DefaultStaffAttendanceRepository(this._api);

  final AuthorizationRepository _api;

  static const _path = 'staff/attendance';

  @override
  Future<AttendancePeriod> period(DateTime from, DateTime to) async {
    final query = {
      'from': calendarDateString(from),
      'to': calendarDateString(to),
    };
    final response = await _api.request(_path, query: query);
    if (response['from'] != query['from'] || response['to'] != query['to']) {
      throw const FormatException('Invalid attendance response.');
    }
    return AttendancePeriod.fromJson(response);
  }

  @override
  Future<StaffAttendance> checkIn(AttendanceItem item) => _save(
    '$_path/check-in',
    {'shift_id': ?item.shiftId, 'exception_id': ?item.exceptionId},
  );

  @override
  Future<StaffAttendance> checkOut(StaffAttendance attendance) =>
      _save('$_path/${Uri.encodeComponent(attendance.id)}/check-out', const {});

  Future<StaffAttendance> _save(String path, Map<String, dynamic> data) async {
    final response = await _api.request(path, method: 'POST', data: data);
    if (response['attendance'] case final Map<dynamic, dynamic> attendance) {
      return StaffAttendance.fromJson(Map<String, dynamic>.from(attendance));
    }
    throw const FormatException('Invalid attendance response.');
  }
}

final staffAttendanceRepositoryProvider = Provider<StaffAttendanceRepository>(
  (ref) => DefaultStaffAttendanceRepository(
    ref.read(authorizationRepositoryProvider),
  ),
);
