import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/staff/staff_shift.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/staff/team_schedule_repository.dart';
import '../authorization/account_session.dart';

/// The current time, replaced in tests.
final teamScheduleClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

class TeamScheduleState {
  const TeamScheduleState({required this.selectedDay, required this.weeks});

  /// The day whose shifts are shown. It also decides the week.
  final DateTime selectedDay;

  /// The weeks opened during this visit, by their first day.
  final Map<DateTime, AsyncValue<TeamScheduleWeek>> weeks;

  DateTime get weekStart => weekStartOf(selectedDay);

  AsyncValue<TeamScheduleWeek> get week =>
      weeks[weekStart] ?? const AsyncLoading();
}

/// The team schedule while its page is open.
///
/// Each week is requested once per visit and kept under its own first day, so
/// a slow answer for one week can never replace another. [refresh] loads the
/// shown week again. Nothing polls or retries by itself, and everything is
/// dropped when the page closes or the signed-in account changes.
class TeamScheduleController extends Notifier<TeamScheduleState> {
  /// The latest request of each week; an older answer is ignored.
  final _latest = <DateTime, int>{};
  int _requests = 0;

  /// Where the weeks are read from.
  @protected
  TeamScheduleRepository get repository =>
      ref.read(teamScheduleRepositoryProvider);

  @override
  TeamScheduleState build() {
    ref.watch(accountSessionProvider.select((account) => account.value?.id));
    _latest.clear();
    final today = nepalDate(ref.watch(teamScheduleClockProvider)());
    _load(weekStartOf(today));
    return TeamScheduleState(selectedDay: today, weeks: const {});
  }

  void selectDay(DateTime day) {
    state = TeamScheduleState(selectedDay: day, weeks: state.weeks);
    if (!_latest.containsKey(state.weekStart)) _load(state.weekStart);
  }

  /// Moves by whole weeks and keeps the day of the week.
  void moveWeeks(int weeks) =>
      selectDay(state.selectedDay.add(Duration(days: 7 * weeks)));

  void goToToday() =>
      selectDay(nepalDate(ref.read(teamScheduleClockProvider)()));

  /// Loads the shown week after an error, showing the loading state again.
  Future<void> retry() async {
    _setWeek(state.weekStart, const AsyncLoading());
    await _load(state.weekStart);
  }

  /// Loads the shown week again while it stays on screen, and forgets the
  /// other weeks so that they are read again when opened. Returns the error of
  /// a failed refresh that left the earlier schedule on screen.
  Future<Object?> refresh() async {
    if (state.week.isLoading) return null; // Already being read.
    return reloadAt(state.selectedDay);
  }

  /// Like [refresh], but shows [day], for example the day of a shift that was
  /// just changed. Answers to earlier requests are ignored.
  Future<Object?> reloadAt(DateTime day) {
    _latest.clear();
    final start = weekStartOf(day);
    final shown = state.weeks[start];
    state = TeamScheduleState(
      selectedDay: day,
      weeks: {if (shown != null && shown.hasValue) start: shown},
    );
    return _load(start);
  }

  Future<Object?> _load(DateTime start) async {
    final request = _latest[start] = ++_requests;
    bool isLatest() => ref.mounted && _latest[start] == request;
    try {
      final week = await repository.week(start);
      if (isLatest()) _setWeek(start, AsyncData(week));
    } catch (error, trace) {
      if (!isLatest()) return null;
      // Someone who may no longer read the schedule must not keep seeing it.
      final denied =
          error is AuthorizationRequestFailure && error.isAccessDenied;
      if (!denied && (state.weeks[start]?.hasValue ?? false)) return error;
      _setWeek(start, AsyncError(error, trace));
    }
    return null;
  }

  void _setWeek(DateTime start, AsyncValue<TeamScheduleWeek> week) =>
      state = TeamScheduleState(
        selectedDay: state.selectedDay,
        weeks: {...state.weeks, start: week},
      );
}

final teamScheduleProvider =
    NotifierProvider.autoDispose<TeamScheduleController, TeamScheduleState>(
      TeamScheduleController.new,
    );
