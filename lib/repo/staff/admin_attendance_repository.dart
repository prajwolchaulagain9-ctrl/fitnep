import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/staff/admin_attendance.dart';
import '../../model/staff/staff_shift.dart';
import '../authorization/authorization_repository.dart';

/// Staff attendance for admins. The server decides who may use it, checks every
/// rule, works out every figure and keeps the history.
abstract class AdminAttendanceRepository {
  Future<AttendanceReview> review();

  /// Shifts and exceptions that start from [from] to [to], both included.
  Future<List<AdminAttendanceEntry>> overview(DateTime from, DateTime to);
  Future<AttendanceRecordHistory> history(String attendanceId);

  /// Settles a missing checkout with the verified [finishTime], or with none
  /// when it could not be verified.
  Future<AdminAttendance> resolveCheckout(
    AdminAttendance attendance, {
    required DateTime? finishTime,
    required String staffReason,
    String? internalNote,
  });

  /// Decides about the whole extra time.
  Future<AdminAttendance> decideExtraHours(
    AdminAttendance attendance, {
    required bool approve,
    String? staffReason,
    String? internalNote,
  });

  Future<List<AttendanceException>> exceptions(DateTime from, DateTime to);

  /// Sending the same [requestId] again returns the exception already saved.
  Future<AttendanceException> createException(
    ExceptionDraft draft, {
    required String requestId,
  });

  /// Only an exception nobody has used can be revoked.
  Future<AttendanceException> revokeException(AttendanceException exception);
}

class DefaultAdminAttendanceRepository implements AdminAttendanceRepository {
  DefaultAdminAttendanceRepository(this._api);

  final AuthorizationRepository _api;

  static const _attendance = 'admin/staff-attendance';
  static const _exceptions = 'admin/attendance-exceptions';

  static String _record(String id) => '$_attendance/${Uri.encodeComponent(id)}';

  @override
  Future<AttendanceReview> review() async =>
      AttendanceReview.fromJson(await _api.request('$_attendance/review'));

  @override
  Future<List<AdminAttendanceEntry>> overview(DateTime from, DateTime to) =>
      _period(_attendance, 'items', from, to, AdminAttendanceEntry.fromJson);

  @override
  Future<AttendanceRecordHistory> history(String attendanceId) async =>
      AttendanceRecordHistory.fromJson(
        await _api.request('${_record(attendanceId)}/history'),
      );

  @override
  Future<AdminAttendance> resolveCheckout(
    AdminAttendance attendance, {
    required DateTime? finishTime,
    required String staffReason,
    String? internalNote,
  }) => _save(
    '${_record(attendance.record.id)}/resolve-checkout',
    {
      'revision': attendance.revision,
      if (finishTime == null)
        'finish_unverified': true
      else
        'finish_time': finishTime.toUtc().toIso8601String(),
      'staff_reason': staffReason,
      'internal_note': ?internalNote,
    },
    'attendance',
    AdminAttendance.fromJson,
  );

  @override
  Future<AdminAttendance> decideExtraHours(
    AdminAttendance attendance, {
    required bool approve,
    String? staffReason,
    String? internalNote,
  }) => _save(
    '${_record(attendance.record.id)}/extra-hours',
    {
      'revision': attendance.revision,
      'decision': approve ? 'approve' : 'reject',
      'staff_reason': ?staffReason,
      'internal_note': ?internalNote,
    },
    'attendance',
    AdminAttendance.fromJson,
  );

  @override
  Future<List<AttendanceException>> exceptions(DateTime from, DateTime to) =>
      _period(
        _exceptions,
        'exceptions',
        from,
        to,
        AttendanceException.fromJson,
      );

  @override
  Future<AttendanceException> createException(
    ExceptionDraft draft, {
    required String requestId,
  }) => _save(
    _exceptions,
    {
      'request_id': requestId,
      'staff_id': draft.staffId,
      'starts_at': draft.startsAt.toUtc().toIso8601String(),
      'ends_at': draft.endsAt.toUtc().toIso8601String(),
      'staff_reason': draft.staffReason,
      'internal_note': ?draft.internalNote,
    },
    'exception',
    AttendanceException.fromJson,
  );

  @override
  Future<AttendanceException> revokeException(AttendanceException exception) =>
      _save(
        '$_exceptions/${Uri.encodeComponent(exception.id)}/revoke',
        {'revision': exception.revision},
        'exception',
        AttendanceException.fromJson,
      );

  Future<List<T>> _period<T>(
    String path,
    String key,
    DateTime from,
    DateTime to,
    T Function(Map<String, dynamic>) read,
  ) async {
    final query = {
      'from': calendarDateString(from),
      'to': calendarDateString(to),
    };
    final response = await _api.request(path, query: query);
    final rows = response[key];
    if (response['from'] != query['from'] ||
        response['to'] != query['to'] ||
        rows is! List) {
      throw const FormatException('Invalid attendance response.');
    }
    return [
      for (final row in rows) read(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<T> _save<T>(
    String path,
    Map<String, dynamic> data,
    String key,
    T Function(Map<String, dynamic>) read,
  ) async {
    final response = await _api.request(path, method: 'POST', data: data);
    if (response[key] case final Map<dynamic, dynamic> saved) {
      return read(Map<String, dynamic>.from(saved));
    }
    throw const FormatException('Invalid attendance response.');
  }
}

final adminAttendanceRepositoryProvider = Provider<AdminAttendanceRepository>(
  (ref) => DefaultAdminAttendanceRepository(
    ref.read(authorizationRepositoryProvider),
  ),
);
