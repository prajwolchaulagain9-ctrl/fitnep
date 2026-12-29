import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _hcSyncTag = 'HealthConnectSync';

/// The status of health-data synchronization.
///
/// [paused] is true when the client has disconnected health data. When paused,
/// the repository returns an empty result without contacting Health Connect or
/// mock fixtures, so no further reads happen.
///
/// [pendingTasks] tracks the IDs of in-flight synchronization operations so
/// they can be cancelled when the client disconnects.
class HealthDataSyncStatus {
  const HealthDataSyncStatus({
    required this.paused,
    required this.pendingTasks,
  });

  final bool paused;
  final Set<String> pendingTasks;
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
    );
  }

  /// Resumes health-data reads (called when the client reconnects).
  void resume() {
    debugPrint('$_hcSyncTag · resume → health-data reads resumed');
    state = HealthDataSyncStatus(
      paused: false,
      pendingTasks: state.pendingTasks,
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
}

/// Controls whether health-data synchronization is active.
///
/// When paused, the repository returns an empty result without contacting
/// Health Connect or mock fixtures, so no further reads happen.
final healthDataSyncControllerProvider =
    NotifierProvider<_HealthDataSyncController, HealthDataSyncStatus>(
      _HealthDataSyncController.new,
    );
