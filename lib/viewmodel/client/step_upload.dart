import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/health_data_record.dart';
import '../../model/client/step_history.dart';
import '../../repo/client/health_connection_store.dart';
import '../../repo/client/step_history_repository.dart';
import 'client_health_data.dart';
import 'health_data_sync_controller.dart';
import 'step_history.dart';

/// How saving the phone's daily steps to FitNep goes.
sealed class StepUploadState {
  const StepUploadState();
}

/// Nothing to save, or nothing tried yet.
class StepUploadIdle extends StepUploadState {
  const StepUploadIdle();
}

class StepUploadSaving extends StepUploadState {
  const StepUploadSaving();
}

/// The server confirmed everything that was sent.
class StepUploadSaved extends StepUploadState {
  const StepUploadSaved();
}

class StepUploadFailed extends StepUploadState {
  const StepUploadFailed(this.error);

  final Object error;
}

/// Saves every fresh Health Connect reading to the client's step history, while
/// Home or Health Data has been opened and the app is in use. Nothing runs in
/// the background.
///
/// Sharing plays no part: storing the client's own history and showing it to
/// the care team are separate choices. Activity minutes and mock data are never
/// sent.
final stepUploadProvider = NotifierProvider<StepUpload, StepUploadState>(
  StepUpload.new,
);

class StepUpload extends Notifier<StepUploadState> {
  bool _running = false;
  List<HealthDataRecord>? _next;

  @override
  StepUploadState build() {
    ref.watch(healthDataOwnerProvider);
    ref.listen(healthDataRecordsProvider, fireImmediately: true, (_, reading) {
      if (reading.isLoading) return;
      if (reading.value case final result?) unawaited(_offer(result.records));
    });
    return const StepUploadIdle();
  }

  /// One upload at a time; only the newest reading waits.
  Future<void> _offer(List<HealthDataRecord> records) async {
    _next = [
      for (final record in records)
        if (!record.isMock &&
            record.day != null &&
            // The server refuses the whole upload for one impossible day.
            (record.steps ?? -1) >= 0 &&
            record.steps! <= maxDailySteps)
          record,
    ];
    if (_running) return;
    _running = true;
    try {
      while (_next != null) {
        final days = _next!;
        _next = null;
        // Also lets a build that offered this reading finish.
        await Future<void>.value();
        if (!ref.mounted) return;
        if (days.isNotEmpty) await _upload(days);
        if (!ref.mounted) return;
      }
    } finally {
      _running = false;
    }
  }

  /// Still the same client, and still connected.
  bool _allowed(String uid) =>
      ref.mounted &&
      ref.read(healthDataOwnerProvider) == uid &&
      ref.read(clientHealthDataConnectedProvider).isConnected &&
      !ref.read(healthDataPausedProvider);

  Future<void> _upload(List<HealthDataRecord> records) async {
    final uid = ref.read(healthDataOwnerProvider);
    if (uid == null || !_allowed(uid)) return;
    final store = ref.read(healthConnectionStoreProvider);
    final history = ref.read(stepHistoryRepositoryProvider);
    try {
      final choice = await store.read(uid);
      if (choice == null || !choice.connected || !_allowed(uid)) return;

      // Every day once per Nepal day, so that late or corrected totals and
      // finished days arrive. In between only what changed.
      final today = stepHistoryDate(nepalToday(records.first.recordedAt));
      final all = choice.sentAllOn != today;
      final sent = store.sent(uid);
      final days =
          {for (final record in records) stepHistoryDate(record.day!): record}
            ..removeWhere(
              (date, record) =>
                  !all &&
                  (sent[date] == record.steps ||
                      date != today && !sent.containsKey(date)),
            );
      if (days.isEmpty) return;

      state = const StepUploadSaving();
      await history.upload(uid, choice.installationId, [
        for (final MapEntry(key: date, value: record) in days.entries)
          (date: date, steps: record.steps!, observedAt: record.recordedAt),
      ]);
      store.addSent(uid, {
        for (final MapEntry(key: date, value: record) in days.entries)
          date: record.steps!,
      });
      if (all) await store.setSentAllOn(uid, today);
      if (!ref.mounted) return;
      ref.invalidate(stepHistoryProvider);
      state = const StepUploadSaved();
    } catch (error) {
      // Not repeated by itself; the next reading sends the days again, which is
      // always safe because each one is a whole total.
      if (ref.mounted) state = StepUploadFailed(error);
    }
  }
}
