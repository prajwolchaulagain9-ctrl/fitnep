import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/admin_attendance.dart';
import '../../shared/data/authorization_repository.dart';
import '../../shared/data/friendly_error.dart';
import '../data/admin_attendance_repository.dart';
import '../../account/providers/account_session.dart';
import '../../staff/providers/own_attendance_controller.dart';

/// Reads one attendance list or record for an admin.
///
/// It is read once when a page opens and again when [refresh] is called.
/// Nothing polls, and everything is dropped when no page shows it, the
/// signed-in account changes or access is refused.
abstract class AdminAttendanceReader<T> extends Notifier<AsyncValue<T>> {
  /// The latest read; an older answer is ignored.
  int _latest = 0;

  /// Changes with the account, so an answer for the previous one is dropped.
  int _session = 0;

  AdminAttendanceRepository get repository =>
      ref.read(adminAttendanceRepositoryProvider);

  Future<T> read();

  @override
  AsyncValue<T> build() {
    ref.watch(accountSessionProvider.select((account) => account.value?.id));
    _session++;
    _latest++;
    // After this build: a read that fails at once may not touch the state yet.
    Future.microtask(() {
      if (ref.mounted) refresh();
    });
    return const AsyncLoading();
  }

  /// Reads again after an error, showing the loading state.
  Future<void> retry() async {
    state = const AsyncLoading();
    await refresh();
  }

  /// Reads again while the present answer stays on screen. Returns the error of
  /// a failed refresh that left it there.
  Future<Object?> refresh() async {
    final request = ++_latest;
    bool isLatest() => ref.mounted && _latest == request;
    try {
      final answer = await read();
      if (isLatest()) state = AsyncData(answer);
    } catch (error, trace) {
      if (!isLatest()) return null;
      final denied =
          error is AuthorizationRequestFailure && error.isAccessDenied;
      if (!denied && state.hasValue) return error;
      state = AsyncError(error, trace);
    }
    return null;
  }
}

class AttendanceReviewController
    extends AdminAttendanceReader<AttendanceReview> {
  @override
  Future<AttendanceReview> read() => repository.review();
}

final attendanceReviewProvider =
    NotifierProvider.autoDispose<
      AttendanceReviewController,
      AsyncValue<AttendanceReview>
    >(AttendanceReviewController.new);

class AttendanceOverviewController
    extends AdminAttendanceReader<List<AdminAttendanceEntry>> {
  AttendanceOverviewController(this.range);

  final AttendanceRange range;

  @override
  Future<List<AdminAttendanceEntry>> read() =>
      repository.overview(range.from, range.to);
}

final attendanceOverviewProvider = NotifierProvider.autoDispose
    .family<
      AttendanceOverviewController,
      AsyncValue<List<AdminAttendanceEntry>>,
      AttendanceRange
    >(AttendanceOverviewController.new);

class AttendanceExceptionsController
    extends AdminAttendanceReader<List<AttendanceException>> {
  AttendanceExceptionsController(this.range);

  final AttendanceRange range;

  @override
  Future<List<AttendanceException>> read() =>
      repository.exceptions(range.from, range.to);
}

final attendanceExceptionsProvider = NotifierProvider.autoDispose
    .family<
      AttendanceExceptionsController,
      AsyncValue<List<AttendanceException>>,
      AttendanceRange
    >(AttendanceExceptionsController.new);

/// One record with its history, and the decisions about it.
class AttendanceRecordController
    extends AdminAttendanceReader<AttendanceRecordHistory> {
  AttendanceRecordController(this.attendanceId);

  final String attendanceId;

  @override
  Future<AttendanceRecordHistory> read() => repository.history(attendanceId);

  /// [finishTime] is null when the finish could not be verified.
  Future<bool> resolveCheckout(
    AdminAttendance attendance, {
    required DateTime? finishTime,
    required String staffReason,
    String? internalNote,
  }) => _save(
    attendance,
    const {'checkout_resolved', 'checkout_corrected'},
    () => repository.resolveCheckout(
      attendance,
      finishTime: finishTime,
      staffReason: staffReason,
      internalNote: internalNote,
    ),
  );

  Future<bool> decideExtraHours(
    AdminAttendance attendance, {
    required bool approve,
    String? staffReason,
    String? internalNote,
  }) => _save(
    attendance,
    {approve ? 'extra_hours_approved' : 'extra_hours_rejected'},
    () => repository.decideExtraHours(
      attendance,
      approve: approve,
      staffReason: staffReason,
      internalNote: internalNote,
    ),
  );

  /// Returns true once the server confirmed the change: in its answer or, when
  /// the answer was lost, in the history read afterwards. False when the
  /// account changed meanwhile.
  Future<bool> _save(
    AdminAttendance attendance,
    Set<String> actions,
    Future<AdminAttendance> Function() send,
  ) async {
    final session = _session;
    final adminId = ref.read(accountSessionProvider).value?.id;
    bool isCurrent() => ref.mounted && _session == session;
    _latest++; // An answer read before this change is out of date.
    try {
      final saved = await send();
      if (!isCurrent()) return false;
      if (state.value case final shown?) {
        // The history follows; until then no decision can be made twice.
        state = AsyncData(
          AttendanceRecordHistory(
            entry: AdminAttendanceEntry(
              item: shown.entry.item,
              staffId: shown.entry.staffId,
              staffName: shown.entry.staffName,
              staffActive: shown.entry.staffActive,
              attendance: saved,
            ),
            history: shown.history,
          ),
        );
      }
      await refresh();
      return isCurrent();
    } catch (error) {
      if (!isCurrent()) return false;
      final readError = await refresh();
      if (!isCurrent()) return false;
      // Another admin's change is never taken for this one.
      final confirmed =
          readError == null &&
          isUnconfirmed(error) &&
          (state.value?.history.any(
                (entry) =>
                    entry.revision == attendance.revision + 1 &&
                    actions.contains(entry.action) &&
                    entry.actorId == adminId,
              ) ??
              false);
      if (!confirmed) rethrow;
      return true;
    }
  }
}

final attendanceRecordProvider = NotifierProvider.autoDispose
    .family<
      AttendanceRecordController,
      AsyncValue<AttendanceRecordHistory>,
      String
    >(AttendanceRecordController.new);

/// Why a change was not made: the server's own reason, or that it is not known
/// whether the change arrived.
String attendanceChangeError(Object error) => isUnconfirmed(error)
    ? 'FitNep could not confirm this change. Check your connection and try '
          'again; it will not be made twice.'
    : friendlyErrorMessage(error, action: 'save this change');

/// True when what is on screen is out of date, so the same change cannot
/// succeed.
bool isOutdatedAttendance(Object error) =>
    error is AuthorizationRequestFailure &&
    const {
      'attendance-changed',
      'attendance-not-found',
      'checkout-not-missing',
      'extra-hours-not-pending',
      'exception-changed',
      'exception-used',
      'exception-not-found',
    }.contains(error.apiCode);
