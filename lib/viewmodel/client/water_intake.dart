import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/water_intake.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/client/water_intake_repository.dart';
import '../../repo/packages/package_repository.dart';
import 'client_engagement.dart';

/// The clock that tells an accidental double tap and how old the amounts are;
/// overridden in tests.
final waterTapClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Two taps on the same amount closer than this are one tap.
const waterDoubleTapWindow = Duration(milliseconds: 600);

/// Amounts read or saved within this time are not read again when the tracker
/// opens.
const waterFreshFor = Duration(minutes: 1);

/// An amount on its way to the server. Its request ID stays the same when it
/// is sent again, so it is never added twice.
typedef WaterAddition = ({String requestId, int amountMl});

enum WaterChangeResult {
  saved,

  /// Nothing was sent: another change is running, or this was a double tap.
  ignored,

  /// The server refused it; nothing was saved.
  refused,

  /// No clear answer. An addition waits as `unsaved`; an undo can be repeated.
  unconfirmed,
}

class WaterTrackerState {
  const WaterTrackerState({
    required this.today,
    this.saving,
    this.unsaved,
    this.undoing,
    this.outdated = false,
  });

  final WaterIntakeToday today;

  /// Shown in the total at once, before the server answers.
  final WaterAddition? saving;

  /// An addition without a clear answer: not in the total until it is sent
  /// again or dropped.
  final WaterAddition? unsaved;

  /// The entry being undone, already left out of the total.
  final WaterIntakeEntry? undoing;

  /// The last refresh failed, so these may be older amounts.
  final bool outdated;

  bool get busy => saving != null || undoing != null;
  bool get canAdd => !busy && unsaved == null;

  int get shownTotalMl =>
      today.totalMl + (saving?.amountMl ?? 0) - (undoing?.amountMl ?? 0);

  /// Whole percent of the target, at most 100, as the server counts it.
  int get percentOfTarget {
    final percent = shownTotalMl * 100 ~/ today.targetMl;
    return percent > 100 ? 100 : percent;
  }

  /// The saved entry that can be undone now.
  WaterIntakeEntry? get latest => today.entries
      .where((entry) => entry.id == today.latestEntryId)
      .firstOrNull;
}

/// Today's water for one client.
final waterTrackerProvider = AsyncNotifierProvider.autoDispose
    .family<WaterTracker, WaterTrackerState, String>(
      WaterTracker.new,
      retry: (_, _) => null,
    );

class WaterTracker extends AsyncNotifier<WaterTrackerState> {
  WaterTracker(this.clientId);

  final String clientId;

  /// Raised by every change, so an older refresh never overwrites it.
  int _changes = 0;
  ({int amountMl, DateTime at})? _lastTap;

  /// When the server last confirmed the amounts on screen.
  DateTime? _confirmedAt;

  /// The read on its way, shared by everyone who asks before it is answered.
  /// One from before a change is not shared: it may miss that change.
  ({int changes, Future<bool> done})? _refreshing;

  WaterIntakeRepository get _repository =>
      ref.read(waterIntakeRepositoryProvider);

  @override
  Future<WaterTrackerState> build() async {
    // An older refresh must not overwrite this read.
    _changes++;
    final today = await ref
        .watch(waterIntakeRepositoryProvider)
        .today(clientId);
    if (ref.mounted) _confirmedAt = _now();
    return WaterTrackerState(today: today);
  }

  DateTime _now() => ref.read(waterTapClockProvider)();

  /// Reads the day again when the amounts are old, from another day or could
  /// not be loaded. For opening the tracker while Home already shows them.
  Future<bool> refreshIfStale() {
    final current = state.value;
    final confirmed = _confirmedAt;
    final now = _now();
    final fresh =
        current != null &&
        !state.hasError &&
        !current.outdated &&
        confirmed != null &&
        now.difference(confirmed).abs() < waterFreshFor &&
        nepalWallClock(now).toIso8601String().startsWith(current.today.date);
    return fresh ? Future.value(true) : refresh();
  }

  /// Reads the day again, for a pull, a return to the app or a new day. The
  /// amounts stay on screen; false means they could not be updated. Calls made
  /// while one is running share it.
  Future<bool> refresh() {
    final running = _refreshing;
    if (running != null && running.changes == _changes) return running.done;
    late final ({int changes, Future<bool> done}) started;
    started = (
      changes: _changes,
      done: _read().whenComplete(() {
        if (identical(_refreshing, started)) _refreshing = null;
      }),
    );
    return (_refreshing = started).done;
  }

  Future<bool> _read() async {
    if (state.isLoading) {
      // The first load, or Try again after a failed one.
      try {
        await future;
        return true;
      } catch (_) {
        return false;
      }
    }
    final before = state.value;
    if (before == null) {
      ref.invalidateSelf();
      return true;
    }
    if (before.busy) return true;
    final changes = _changes;
    try {
      final today = await _repository.today(clientId);
      if (!ref.mounted || changes != _changes) return true;
      _confirmedAt = _now();
      state = AsyncData(
        WaterTrackerState(today: today, unsaved: state.value?.unsaved),
      );
      return true;
    } catch (error, stack) {
      if (!ref.mounted || changes != _changes) return true;
      state = error is AuthorizationRequestFailure && error.isAccessDenied
          ? AsyncError(error, stack)
          : AsyncData(
              WaterTrackerState(
                today: before.today,
                unsaved: state.value?.unsaved,
                outdated: true,
              ),
            );
      return false;
    }
  }

  Future<({WaterChangeResult result, Object? error})> add(int amountMl) {
    final now = _now();
    final last = _lastTap;
    if (state.value?.canAdd != true ||
        (last != null &&
            last.amountMl == amountMl &&
            now.difference(last.at).abs() < waterDoubleTapWindow)) {
      return Future.value((result: WaterChangeResult.ignored, error: null));
    }
    _lastTap = (amountMl: amountMl, at: now);
    return _send((requestId: newPackageRequestId(), amountMl: amountMl));
  }

  /// Sends the unsaved addition again with its own request ID.
  Future<({WaterChangeResult result, Object? error})> retryUnsaved() {
    final unsaved = state.value?.unsaved;
    if (unsaved == null || state.value!.busy) {
      return Future.value((result: WaterChangeResult.ignored, error: null));
    }
    return _send(unsaved);
  }

  /// Drops the unsaved addition, then checks whether it was saved after all.
  Future<void> dropUnsaved() async {
    final current = state.value;
    if (current == null || current.busy) return;
    // A read from before this may miss it, so it is read once more.
    _changes++;
    state = AsyncData(
      WaterTrackerState(today: current.today, outdated: current.outdated),
    );
    await refresh();
  }

  Future<({WaterChangeResult result, Object? error})> _send(
    WaterAddition addition,
  ) async {
    final before = state.value!.today;
    _changes++;
    state = AsyncData(WaterTrackerState(today: before, saving: addition));
    try {
      final change = await _repository.add(
        clientId,
        amountMl: addition.amountMl,
        requestId: addition.requestId,
      );
      if (ref.mounted) await _apply(before, change, added: change.entry);
      return (result: WaterChangeResult.saved, error: null);
    } catch (error) {
      final refused = _isRefused(error);
      if (ref.mounted) {
        state = AsyncData(
          WaterTrackerState(today: before, unsaved: refused ? null : addition),
        );
      }
      return (
        result: refused
            ? WaterChangeResult.refused
            : WaterChangeResult.unconfirmed,
        error: error,
      );
    }
  }

  /// Takes back the latest entry of today.
  Future<({WaterChangeResult result, Object? error})> undoLatest() async {
    final current = state.value;
    final entry = current?.latest;
    if (current == null || entry == null || current.busy) {
      return (result: WaterChangeResult.ignored, error: null);
    }
    final before = current.today;
    _changes++;
    // The same amount may be added again right after an undo.
    _lastTap = null;
    state = AsyncData(
      WaterTrackerState(
        today: before,
        undoing: entry,
        unsaved: current.unsaved,
      ),
    );
    try {
      final change = await _repository.undo(clientId, entry.id);
      if (ref.mounted) {
        await _apply(
          before,
          change,
          removed: entry.id,
          unsaved: current.unsaved,
        );
      }
      return (result: WaterChangeResult.saved, error: null);
    } catch (error) {
      if (ref.mounted) {
        state = AsyncData(
          WaterTrackerState(today: before, unsaved: current.unsaved),
        );
        // Another phone may have changed the day, or the undo did arrive.
        await refresh();
      }
      return (
        result: _isRefused(error)
            ? WaterChangeResult.refused
            : WaterChangeResult.unconfirmed,
        error: error,
      );
    }
  }

  /// Shows the server's new totals. When its day or entries are not the ones
  /// on screen (midnight passed, or another phone added water), reads the day
  /// again.
  Future<void> _apply(
    WaterIntakeToday before,
    WaterIntakeChange change, {
    WaterIntakeEntry? added,
    String? removed,
    WaterAddition? unsaved,
  }) async {
    final entries = [
      for (final entry in before.entries)
        if (entry.id != removed && entry.id != added?.id) entry,
      ?added,
    ];
    final total = entries.fold(0, (sum, entry) => sum + entry.amountMl);
    final known = change.date == before.date && total == change.totalMl;
    if (known) _confirmedAt = _now();
    state = AsyncData(
      WaterTrackerState(
        today: known ? before.saved(change, entries) : before,
        unsaved: unsaved,
      ),
    );
    ref.invalidate(clientEngagementProvider(clientId));
    if (!known) await refresh();
  }

  static bool _isRefused(Object error) =>
      error is AuthorizationRequestFailure &&
      switch (error.statusCode) {
        null || 408 || 429 => false,
        final status => status < 500,
      };
}
