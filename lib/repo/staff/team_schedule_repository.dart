import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/staff/staff_shift.dart';
import '../authorization/authorization_repository.dart';

abstract class TeamScheduleRepository {
  /// The scheduled team for the week that starts on [weekStart] (a Sunday),
  /// refused (403) by the server for a role that may not read it.
  Future<TeamScheduleWeek> week(DateTime weekStart);
}

class DefaultTeamScheduleRepository implements TeamScheduleRepository {
  DefaultTeamScheduleRepository(this._authorizationRepository);

  final AuthorizationRepository _authorizationRepository;

  @override
  Future<TeamScheduleWeek> week(DateTime weekStart) => readScheduleWeek(
    _authorizationRepository,
    'staff/shifts',
    weekStart,
    StaffShift.fromJson,
  );
}

/// Reads one week from a schedule route. The staff and admin routes take the
/// same dates and answer in the same form, with different [parse]d shifts.
Future<TeamScheduleWeek> readScheduleWeek(
  AuthorizationRepository api,
  String path,
  DateTime weekStart,
  StaffShift Function(Map<String, dynamic>) parse,
) async {
  // The server lists a shift under the date it starts, so the day before is
  // needed for a night shift that runs into the first morning.
  final from = calendarDateString(weekStart.subtract(const Duration(days: 1)));
  final to = calendarDateString(weekStart.add(const Duration(days: 6)));
  final response = await api.request(path, query: {'from': from, 'to': to});
  if (response
      case {
        'from': final String gotFrom,
        'to': final String gotTo,
        'shifts': final List<dynamic> rows,
      }
      when gotFrom == from && gotTo == to) {
    return TeamScheduleWeek(weekStart, [
      for (final row in rows) parse(Map<String, dynamic>.from(row as Map)),
    ]);
  }
  throw const FormatException('Invalid team schedule response.');
}

final teamScheduleRepositoryProvider = Provider<TeamScheduleRepository>(
  (ref) =>
      DefaultTeamScheduleRepository(ref.read(authorizationRepositoryProvider)),
);
