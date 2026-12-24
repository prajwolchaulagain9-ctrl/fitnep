import 'package:dio/dio.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/model/staff/staff_shift.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// `GET /staff/attendance` for the requested dates.
Map<String, dynamic> attendancePeriodJson(
  Map<String, dynamic> query, {
  required DateTime now,
  List<Map<String, dynamic>> items = const [],
  Map<String, dynamic>? open,
}) => {
  'from': query['from'],
  'to': query['to'],
  'now': now.toIso8601String(),
  'open_attendance': open,
  'items': [
    for (final item in items)
      if ((item['date'] as String).compareTo(query['from'] as String) >= 0 &&
          (item['date'] as String).compareTo(query['to'] as String) <= 0)
        item,
  ],
};

/// One own shift, or with [exceptionReason] an approved exception at the same
/// times, without any attendance unless [attendance] is given.
Map<String, dynamic> attendanceItemJson(
  String id,
  DateTime date,
  String type, {
  String state = 'upcoming',
  bool canCheckIn = false,
  String? exceptionReason,
  Map<String, dynamic>? attendance,
}) {
  final times = StaffShiftType.values.byName(type).officialTimes(date);
  final start = nepalWallClockToUtc(times.start);
  final isException = exceptionReason != null;
  return {
    'attendance_id': 'a-$id',
    'kind': isException ? 'exception' : 'shift',
    'shift_id': isException ? null : id,
    'exception_id': isException ? id : null,
    'date': calendarDateString(date),
    'shift_type': isException ? null : type,
    'starts_at': start.toIso8601String(),
    'ends_at': nepalWallClockToUtc(times.end).toIso8601String(),
    'staff_reason': exceptionReason,
    'check_in_opens_at': start
        .subtract(const Duration(minutes: 30))
        .toIso8601String(),
    'state': attendance?['state'] ?? state,
    'can_check_in': canCheckIn,
    'attendance': attendance,
  };
}

/// The attendance of the shift [id], open unless [checkOut] or [changes] says
/// otherwise. [checkIn] and [checkOut] are Nepal wall-clock times.
Map<String, dynamic> attendanceRecordJson(
  String id,
  DateTime date,
  String type, {
  required DateTime checkIn,
  DateTime? checkOut,
  String arrival = 'on_time',
  Map<String, dynamic> changes = const {},
}) {
  final times = StaffShiftType.values.byName(type).officialTimes(date);
  final open = checkOut == null;
  return {
    'id': 'a-$id',
    'kind': 'shift',
    'shift_id': id,
    'exception_id': null,
    'date': calendarDateString(date),
    'shift_type': type,
    'scheduled_starts_at': nepalWallClockToUtc(times.start).toIso8601String(),
    'scheduled_ends_at': nepalWallClockToUtc(times.end).toIso8601String(),
    'check_in_at': nepalWallClockToUtc(checkIn).toIso8601String(),
    'check_out_at': open
        ? null
        : nepalWallClockToUtc(checkOut).toIso8601String(),
    'check_out_source': open ? null : 'staff',
    'finish_unverified': false,
    'arrival': arrival,
    'scheduled_seconds': times.end.difference(times.start).inSeconds,
    'early_seconds': 0,
    'late_seconds': 0,
    'actual_seconds': open ? null : checkOut.difference(checkIn).inSeconds,
    'within_shift_seconds': open
        ? null
        : checkOut.difference(checkIn).inSeconds,
    'extra_seconds': open ? null : 0,
    'left_early_seconds': open ? null : 0,
    'extra_hours': {
      'status': 'none',
      'seconds': 0,
      'decided_at': null,
      'staff_reason': null,
    },
    'resolution': null,
    'state': open ? 'checked_in' : 'checked_out',
    'can_check_out': open,
    'self_check_out_until': nepalWallClockToUtc(
      times.end.add(const Duration(hours: 4)),
    ).toIso8601String(),
    'revision': 1,
    ...changes,
  };
}

AuthorizationRequestFailure attendanceFailure(
  int? status,
  String message, {
  String? code,
}) => AuthorizationRequestFailure(
  message,
  host: 'api.example.test',
  type: status == null
      ? DioExceptionType.connectionError
      : DioExceptionType.badResponse,
  statusCode: status,
  apiCode: code,
);

/// Answers the staff attendance requests like the server, for one person.
class AttendanceApi extends Fake implements AuthorizationRepository {
  AttendanceApi(this.now, [this.items = const []]);

  DateTime now;
  List<Map<String, dynamic>> items;
  Map<String, dynamic>? open;

  /// Refuses every read, or every check-in and check-out.
  Object? readError;
  Object? saveError;

  /// Saves, but the answer never arrives.
  bool loseAnswers = false;

  /// Holds reads and saves back until it completes.
  Future<void> Function(String method)? wait;

  /// The attendance a check-in or check-out leads to, by shift or exception.
  final results = <String, Map<String, dynamic>>{};
  final requests = <String>[];
  final bodies = <Map<String, dynamic>?>[];

  int count(String request) => requests.where((r) => r == request).length;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path == 'staff/shifts') return {...query!, 'shifts': const []};
    requests.add(
      method == 'GET'
          ? '$method $path ${query!['from']}..${query['to']}'
          : '$method $path',
    );
    if (method == 'GET') {
      await wait?.call(method);
      if (readError case final error?) throw error;
      return attendancePeriodJson(query!, now: now, items: items, open: open);
    }
    bodies.add(data);
    await wait?.call(method);
    if (saveError case final error?) throw error;
    final id = path.endsWith('/check-in')
        ? (data!['shift_id'] ?? data['exception_id']) as String
        : path.split('/')[2].substring(2);
    final saved = results[id]!;
    open = saved['check_out_at'] == null ? saved : null;
    items = [
      for (final item in items)
        item['attendance_id'] == saved['id']
            ? {
                ...item,
                'state': saved['state'],
                'can_check_in': false,
                'attendance': saved,
              }
            : item,
    ];
    if (loseAnswers) throw attendanceFailure(null, 'No connection.');
    return {'attendance': saved};
  }
}
