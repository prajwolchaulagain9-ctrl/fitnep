import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/staff/staff_attendance.dart';
import '../../model/staff/staff_shift.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/shared/friendly_error.dart';
import '../../repo/staff/staff_attendance_repository.dart';
import '../authorization/account_session.dart';
import 'team_schedule_controller.dart';

/// The first and last Nepal date to read.
typedef AttendanceRange = ({DateTime from, DateTime to});

/// Around [today]: a night shift from the evening before, and the week ahead
/// for the next shift.
AttendanceRange currentAttendanceRange(DateTime today) => (
  from: today.subtract(const Duration(days: 1)),
  to: today.add(const Duration(days: 7)),
);

/// Sunday to Saturday.
AttendanceRange attendanceWeek(DateTime weekStart) =>
    (from: weekStart, to: weekStart.add(const Duration(days: 6)));

/// The signed-in person's own attendance in one range of dates.
///
/// It is read once when a page opens and again when [refresh] is called.
/// Nothing polls or is sent again by itself, and everything is dropped when no
/// page shows it or the signed-in account changes.
class OwnAttendanceController extends Notifier<AsyncValue<AttendancePeriod>> {
  OwnAttendanceController(this.range);

  final AttendanceRange range;

  /// The latest read; an older answer is ignored.
  int _latest = 0;
  bool _saving = false;

  /// Changes with the account, so an answer for the previous one is dropped.
  int _session = 0;

  StaffAttendanceRepository get _repository =>
      ref.read(staffAttendanceRepositoryProvider);

  @override
  AsyncValue<AttendancePeriod> build() {
    ref.watch(accountSessionProvider.select((account) => account.value?.id));
    _saving = false;
    _session++;
    _latest++;
    // After this build: a read that fails at once may not touch the state yet.
    Future.microtask(() {
      if (ref.mounted) _load();
    });
    return const AsyncLoading();
  }

  /// Reads again after an error, showing the loading state.
  Future<void> retry() async {
    state = const AsyncLoading();
    await _load();
  }

  /// Reads again while the present answer stays on screen. Returns the error of
  /// a failed refresh that left it there.
  Future<Object?> refresh() async =>
      state.isLoading || _saving ? null : await _load();

  /// Null when the account changed meanwhile: the answer is not theirs.
  Future<StaffAttendance?> checkIn(AttendanceItem item) =>
      _save(item.attendanceId, () => _repository.checkIn(item));

  Future<StaffAttendance?> checkOut(StaffAttendance attendance) =>
      _save(attendance.id, () => _repository.checkOut(attendance));

  /// Success means the server confirmed it: in its answer, or, when the answer
  /// was lost, in the attendance read afterwards.
  Future<StaffAttendance?> _save(
    String attendanceId,
    Future<StaffAttendance> Function() send,
  ) async {
    final wasOpen = state.value?.openAttendance?.id == attendanceId;
    final session = _session;
    bool isCurrent() => ref.mounted && _session == session;
    _saving = true;
    _latest++; // An answer read before this change is out of date.
    try {
      final saved = await send();
      if (!isCurrent()) return null;
      if (state.value case final period?) {
        state = AsyncData(period.withAttendance(saved));
      }
      await _load();
      return isCurrent() ? saved : null;
    } catch (error) {
      if (!isCurrent()) return null;
      final readError = await _load();
      if (!isCurrent()) return null;
      if (readError != null || !isUnconfirmed(error)) rethrow;
      final period = state.value;
      final now =
          period?.itemFor(attendanceId)?.attendance ??
          (period?.openAttendance?.id == attendanceId
              ? period!.openAttendance
              : null);
      if (now != null && now.isOpen != wasOpen) return now;
      rethrow;
    } finally {
      if (isCurrent()) _saving = false;
    }
  }

  Future<Object?> _load() async {
    final request = ++_latest;
    bool isLatest() => ref.mounted && _latest == request;
    try {
      final period = await _repository.period(range.from, range.to);
      if (isLatest()) state = AsyncData(period);
    } catch (error, trace) {
      if (!isLatest()) return null;
      // Someone who may no longer read this must not keep seeing it.
      final denied =
          error is AuthorizationRequestFailure && error.isAccessDenied;
      if (!denied && state.hasValue) return error;
      state = AsyncError(error, trace);
    }
    return null;
  }
}

final ownAttendanceProvider = NotifierProvider.autoDispose
    .family<
      OwnAttendanceController,
      AsyncValue<AttendancePeriod>,
      AttendanceRange
    >(OwnAttendanceController.new);

/// Today's attendance: the My attendance card and the staff Home.
AttendanceRange currentAttendanceRangeOf(WidgetRef ref) =>
    currentAttendanceRange(nepalDate(ref.read(teamScheduleClockProvider)()));

/// True when it is not known whether the change reached the server.
bool isUnconfirmed(Object error) => switch (error) {
  AuthorizationRequestFailure(:final statusCode?) =>
    statusCode < 400 || statusCode >= 500,
  AuthorizationRequestFailure() || FormatException() => true,
  _ => false,
};

/// Why a check-in or check-out was not confirmed. [action] is "check-in" or
/// "check-out".
String attendanceError(Object error, String action) => isUnconfirmed(error)
    ? 'FitNep could not confirm your $action. Check your connection and try '
          'again; it will not be recorded twice.'
    : friendlyErrorMessage(error, action: 'record your $action');
