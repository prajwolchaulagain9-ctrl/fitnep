import 'package:cloud_firestore/cloud_firestore.dart'
    show FieldValue, SetOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/shared/app_config.dart';
import '../../repo/client/health_data_repository.dart';
import 'health_connect_repository.dart' show healthConnectHealthDataRepositoryProvider;
import '../../repo/shared/firebase_providers.dart';
import '../authentication/authentication_controller.dart'
    show authenticationStateProvider;

const _hcSyncTag = 'HealthConnectSync';

/// The status of health-data synchronization.
///
/// [paused] is true when the client has disconnected health data. When paused,
/// the repository returns an empty result without contacting Health Connect or
/// mock fixtures, so no further reads happen.
///
/// [pendingTasks] tracks the IDs of in-flight synchronization operations so
/// they can be cancelled when the client disconnects.
///
/// [isSyncing] is true while a foreground synchronization is in flight, so the
/// UI can reflect ongoing work without interrupting the currently visible data.
///
/// [lastError] holds the most recent synchronization failure message, if any.
///
/// [lastSuccessfulSync] holds the time of the last successful synchronization,
/// so the UI can display when activity data was last synchronized to Firestore.
class HealthDataSyncStatus {
  const HealthDataSyncStatus({
    required this.paused,
    required this.pendingTasks,
    this.isSyncing = false,
    this.lastError,
    this.lastSuccessfulSync,
  });

  final bool paused;
  final Set<String> pendingTasks;
  final bool isSyncing;
  final String? lastError;
  final DateTime? lastSuccessfulSync;
}

/// Controls whether health-data reads are allowed.
///
/// When paused, the repository returns an empty result without contacting
/// Health Connect or mock fixtures. This is used when the client disconnects
/// health data to immediately stop all read operations.
class _HealthDataSyncController extends Notifier<HealthDataSyncStatus> {
  @override
  HealthDataSyncStatus build() =>
      const HealthDataSyncStatus(paused: false, pendingTasks: {});

  /// Pauses all health-data reads.
  void pause() {
    debugPrint('$_hcSyncTag · pause → health-data reads paused');
    state = HealthDataSyncStatus(
      paused: true,
      pendingTasks: state.pendingTasks,
      isSyncing: state.isSyncing,
      lastError: state.lastError,
      lastSuccessfulSync: state.lastSuccessfulSync,
    );
  }

  /// Resumes health-data reads (called when the client reconnects).
  void resume() {
    debugPrint('$_hcSyncTag · resume → health-data reads resumed');
    state = HealthDataSyncStatus(
      paused: false,
      pendingTasks: state.pendingTasks,
      isSyncing: state.isSyncing,
      lastError: state.lastError,
      lastSuccessfulSync: state.lastSuccessfulSync,
    );
  }

  /// Registers a pending synchronization task by ID.
  void addPendingTask(String taskId) {
    state = HealthDataSyncStatus(
      paused: state.paused,
      pendingTasks: {...state.pendingTasks, taskId},
    );
  }

  /// Removes a completed or cancelled synchronization task by ID.
  void removePendingTask(String taskId) {
    final updated = Set<String>.from(state.pendingTasks)..remove(taskId);
    state = HealthDataSyncStatus(paused: state.paused, pendingTasks: updated);
  }

  /// Cancels all pending synchronization tasks.
  void cancelAllPendingTasks() {
    state = HealthDataSyncStatus(paused: state.paused, pendingTasks: {});
  }

  /// Marks a synchronization task as started.
  ///
  /// Prevents multiple simultaneous synchronization operations: if a task with
  /// the same ID is already pending, the state is left unchanged.
  void startSync(String taskId) {
    if (state.pendingTasks.contains(taskId)) return;
    debugPrint('$_hcSyncTag · startSync → $taskId');
    state = HealthDataSyncStatus(
      paused: state.paused,
      pendingTasks: {...state.pendingTasks, taskId},
      isSyncing: true,
      lastError: null,
    );
  }

  /// Marks a synchronization task as completed successfully.
  ///
  /// When [lastSuccessfulSync] is provided, it updates the in-memory status
  /// so the UI can reflect the latest successful sync time immediately.
  void completeSync(String taskId, {DateTime? lastSuccessfulSync}) {
    final updated = Set<String>.from(state.pendingTasks)..remove(taskId);
    debugPrint('$_hcSyncTag · completeSync → $taskId (remaining=${updated.length})');
    state = HealthDataSyncStatus(
      paused: state.paused,
      pendingTasks: updated,
      isSyncing: updated.isNotEmpty,
      lastError: null,
      lastSuccessfulSync: lastSuccessfulSync ?? state.lastSuccessfulSync,
    );
  }

  /// Marks a synchronization task as failed with [error].
  void failSync(String taskId, String error) {
    final updated = Set<String>.from(state.pendingTasks)..remove(taskId);
    debugPrint('$_hcSyncTag · failSync → $taskId error=$error');
    state = HealthDataSyncStatus(
      paused: state.paused,
      pendingTasks: updated,
      isSyncing: updated.isNotEmpty,
      lastError: error,
    );
  }

  /// Synchronizes activity data from Health Connect to Firestore.
  ///
  /// Reads real activity data through [HealthDataRepository], then writes each
  /// record to `client_records/{uid}/activity-data` in Firestore. Mock data is
  /// never synchronized. Safe to call repeatedly: calls made while one is
  /// running are skipped via [isSyncing].
  Future<void> sync() async {
    if (state.paused) {
      debugPrint('$_hcSyncTag · sync → paused, skipping');
      return;
    }
    if (state.isSyncing) {
      debugPrint('$_hcSyncTag · sync → already syncing, skipping');
      return;
    }

    const taskId = 'health_connect_sync';
    startSync(taskId);

    try {
      // Never synchronize mock fixture data to Firestore.
      if (AppConfig.healthDataMockEnabled) {
        debugPrint('$_hcSyncTag · sync → mock mode enabled, skipping write');
        completeSync(taskId);
        return;
      }

      // The repository checks Health Connect availability and permissions
      // before reading, and returns an error result when either is missing.
      final repository = ref.read(healthConnectHealthDataRepositoryProvider);
      final result = await repository.getStepsAndActivity();

      if (result.hasError) {
        failSync(
          taskId,
          result.error ?? 'Failed to read activity data from Health Connect.',
        );
        return;
      }

      final user = ref.read(authenticationStateProvider).asData?.value;
      if (user == null) {
        failSync(taskId, 'Not authenticated.');
        return;
      }

      final firestore = ref.read(firestoreProvider);
      final batch = firestore.batch();
      for (final record in result.records) {
        final docId = record.syncKey(user.uid);
        final docRef = firestore
            .collection('client_records')
            .doc(user.uid)
            .collection('activity-data')
            .doc(docId);
        batch.set(docRef, {
          'steps': record.steps,
          'active_minutes': record.activeMinutes,
          'distance_meters': record.distance,
          'active_calories_kcal': record.activeCalories,
          'recorded_at': record.recordedAt,
          'source': record.source,
          'is_mock': record.isMock,
        }, SetOptions(merge: true));
      }
      await batch.commit();

      // Persist the last successful sync timestamp for the authenticated client.
      // Written only for real (non-mock) successful synchronizations, after all
      // activity records have been committed. Future background sync uses the
      // same path, so the timestamp stays consistent across both.
      await firestore
          .collection('client_records')
          .doc(user.uid)
          .collection('activity_sync_state')
          .doc('metadata')
          .set({
        'uid': user.uid,
        'last_successful_sync': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      debugPrint(
          '$_hcSyncTag · sync → wrote ${result.records.length} activity records to Firestore');
      completeSync(taskId, lastSuccessfulSync: DateTime.now());
    } on Exception catch (e) {
      failSync(taskId, e.toString());
    }
  }
}

/// Controls whether health-data synchronization is active.
///
/// When paused, the repository returns an empty result without contacting
/// Health Connect or mock fixtures, so no further reads happen.
final healthDataSyncControllerProvider =
    NotifierProvider<_HealthDataSyncController, HealthDataSyncStatus>(
      _HealthDataSyncController.new,
    );
