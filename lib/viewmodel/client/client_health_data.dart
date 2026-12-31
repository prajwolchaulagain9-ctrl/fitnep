import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/health_data_record.dart';
import '../../model/shared/app_config.dart';
import '../../repo/client/health_data_repository.dart';
import '../../repo/shared/firebase_providers.dart';
import '../authentication/authentication_controller.dart'
    show authenticationStateProvider;
import '../authentication/privacy_preferences_controller.dart'
    show privacyPreferencesControllerProvider;
import 'health_connect_service.dart'
    show HealthConnectService, HealthConnectStatus;
export 'health_connect_service.dart' show HealthConnectStatus;
import 'health_connect_repository.dart'
    show healthConnectHealthDataRepositoryProvider;
import 'health_data_sync_controller.dart' show healthDataSyncControllerProvider;

const _hcConnTag = 'HealthConnectConn';

/// Whether the client's phone health data is connected to FitNep.
///
/// Part 3 of "Connect My Phone's Health Data": real Health Connect permission
/// handling replaces the Part 1 toggle. This provider now delegates to
/// [HealthConnectService] which talks to the Android system through a method
/// channel. No fabricated readings are ever shown.
///
/// The connection state reflects whether the client has granted Health Connect
/// permissions for steps and activity data. If the client denies permission,
/// other FitNep features continue to work normally.
final clientHealthDataConnectedProvider =
    NotifierProvider<_HealthDataConnection, HealthConnectStatus>(
      _HealthDataConnection.new,
    );

class _HealthDataConnection extends Notifier<HealthConnectStatus> {
  final _service = HealthConnectService();

  @override
  HealthConnectStatus build() => HealthConnectStatus.notRequested;

  /// Whether the client has granted Health Connect permissions.
  bool get connected => state == HealthConnectStatus.granted;

  /// Check whether Health Connect is available on this device.
  Future<bool> isAvailable() async {
    final available = await _service.isAvailable();
    debugPrint('$_hcConnTag · isAvailable → $available');
    return available;
  }

  /// Query the system for the current permission status and update state.
  Future<HealthConnectStatus> refreshStatus() async {
    final status = await _service.getStatus();
    debugPrint('$_hcConnTag · refreshStatus → state=$status');
    state = status;
    return status;
  }

  /// Request Health Connect permissions from the system.
  ///
  /// Only called after the client presses Continue on the explanation screen.
  Future<HealthConnectStatus> connect() async {
    debugPrint('$_hcConnTag · connect → starting');
    final available = await _service.isAvailable();
    if (!available) {
      debugPrint('$_hcConnTag · connect → Health Connect unavailable');
      state = HealthConnectStatus.unavailable;
      return HealthConnectStatus.unavailable;
    }

    final syncController = ref.read(healthDataSyncControllerProvider.notifier);
    syncController.resume();

    final status = await _service.requestPermissions();
    debugPrint('$_hcConnTag · connect → requestPermissions result=$status');
    state = status;
    debugPrint('$_hcConnTag · connect → state set to $status');

    // Invalidate cached data providers so the UI refreshes with real data
    // after a successful connection.
    ref.invalidate(healthDataRecordsProvider);
    ref.invalidate(healthDataTodayProvider);
    debugPrint('$_hcConnTag · connect → invalidated health data providers');

    return status;
  }

  /// Disconnects health data: stops all future reads, cancels pending
  /// synchronization, revokes permissions, and clears cached state.
  ///
  /// Note: this does not revoke the operating system's Health Connect
  /// permission. The client may need to revoke it through Android Health
  /// Connect settings. FitNep stops its own reads regardless.
  Future<void> disconnect() async {
    debugPrint('$_hcConnTag · disconnect → starting');
    final syncController = ref.read(healthDataSyncControllerProvider.notifier);

    // Cancel any pending synchronization tasks.
    syncController.cancelAllPendingTasks();

    // Pause all future reads.
    syncController.pause();

    // Attempt to revoke permissions through Health Connect. On Android there
    // is no public API to programmatically revoke Health Connect permissions,
    // so this may return false. FitNep stops its own reads regardless.
    await _service.revokePermissions();

    // Update connection state to disconnected.
    debugPrint('$_hcConnTag · disconnect → state=notRequested');
    state = HealthConnectStatus.notRequested;

    // Clear cached health-data provider state so the dashboard updates
    // immediately to show the disconnected state.
    ref.invalidate(healthDataRecordsProvider);
    ref.invalidate(healthDataTodayProvider);
    debugPrint('$_hcConnTag · disconnect → invalidated health data providers');
  }
}

/// Selects the mock or production health-data repository based on
/// [AppConfig.healthDataMockEnabled]. Mock mode is opt-in and disabled by
/// default so mock data never appears in production unless explicitly enabled.
final healthDataRepositoryProvider = Provider<HealthDataRepository>((ref) {
  if (AppConfig.healthDataMockEnabled) {
    debugPrint('$_hcConnTag · healthDataRepositoryProvider → MOCK repository selected');
    return const MockHealthDataRepository();
  }
  debugPrint('$_hcConnTag · healthDataRepositoryProvider → Health Connect repository selected');
  return ref.watch(healthConnectHealthDataRepositoryProvider);
});

/// Reads step count, distance, activity minutes and active calories from the
/// selected repository.
///
/// When mock mode is enabled, returns fixture records explicitly labelled
/// `source: MOCK_FIXTURE` and `isMock: true`. When mock mode is disabled,
/// returns real Health Connect status (empty records until reads are
/// implemented). Never mixes mock and real records.
///
/// Returns an empty error result when synchronization is paused (the client
/// has disconnected health data), so no reads happen after disconnection.
final healthDataRecordsProvider = FutureProvider.autoDispose<HealthDataResult>((
  ref,
) async {
  final syncStatus = ref.watch(healthDataSyncControllerProvider);
  debugPrint('$_hcConnTag · healthDataRecordsProvider → paused=${syncStatus.paused}');
  if (syncStatus.paused) {
    debugPrint('$_hcConnTag · healthDataRecordsProvider → disconnected, returning early (no reads)');
    return const HealthDataResult(
      records: [],
      hasError: true,
      error: 'Health data is disconnected.',
    );
  }
  final repository = ref.watch(healthDataRepositoryProvider);
  debugPrint('$_hcConnTag · healthDataRecordsProvider → calling repository.getStepsAndActivity');
  return repository.getStepsAndActivity();
});

/// Today's aggregated health data (steps, distance, active minutes and active
/// calories) from the selected repository.
///
/// Depends on [healthDataRecordsProvider], so refreshing that provider also
/// refreshes this one. Returns [HealthDataToday] with today's totals, latest
/// recording date, and source label ("MOCK DATA" or "HEALTH CONNECT").
///
/// Returns empty data when synchronization is paused.
final healthDataTodayProvider = FutureProvider<HealthDataToday>((ref) async {
  final syncStatus = ref.watch(healthDataSyncControllerProvider);
  debugPrint('$_hcConnTag · healthDataTodayProvider → paused=${syncStatus.paused}');
  if (syncStatus.paused) {
    debugPrint('$_hcConnTag · healthDataTodayProvider → disconnected, returning empty');
    return const HealthDataToday(
      totalSteps: 0,
      totalActiveMinutes: 0,
      totalDistanceMeters: null,
      totalActiveCaloriesKcal: null,
      latestRecordedAt: null,
      sourceDisplayLabel: '—',
      isMock: false,
      hasData: false,
    );
  }
  debugPrint('$_hcConnTag · healthDataTodayProvider → awaiting healthDataRecordsProvider');
  final result = await ref.watch(healthDataRecordsProvider.future);
  debugPrint(
      '$_hcConnTag · healthDataTodayProvider → records result: hasData=${result.hasData} '
      'recordCount=${result.records.length} hasError=${result.hasError} error=${result.error}');
  return HealthDataToday.fromRecords(result.records);
});

/// Synchronizes activity data from Health Connect to Firestore when the app
/// opens and when it returns to the foreground.
///
/// Only syncs when all of the following hold:
/// - [uid] matches the currently authenticated client's UID.
/// - Health data is connected (not paused in [healthDataSyncControllerProvider]).
/// - [shareActivityData] privacy preference is enabled.
///
/// Multiple simultaneous synchronization operations are prevented by the
/// controller's [isSyncing] flag. Rapid repeated synchronization during
/// lifecycle changes is avoided with a 30-second debounce.
///
/// Existing activity screen data remains visible while synchronization runs;
/// no providers are invalidated during the sync.
final healthDataSyncProvider = Provider.autoDispose.family<void, String>((
  ref,
  uid,
) {
  final syncController = ref.read(healthDataSyncControllerProvider.notifier);
  var active = true;
  DateTime? lastSyncAt;

  Future<void> sync() async {
    if (!active || !ref.mounted) return;

    // Avoid unnecessary repeated synchronization during rapid lifecycle changes.
    final now = DateTime.now();
    if (lastSyncAt != null &&
        now.difference(lastSyncAt!) < const Duration(seconds: 30)) {
      debugPrint('$_hcConnTag · sync → skipped (recent sync within 30s)');
      return;
    }
    lastSyncAt = now;

    // Only sync for the authenticated client whose UID matches.
    final authState = ref.read(authenticationStateProvider);
    if (authState.asData?.value?.uid != uid) {
      debugPrint('$_hcConnTag · sync → not authenticated as $uid');
      return;
    }

    // Only sync when the client has enabled activity-data sharing.
    try {
      final prefs = await ref.read(privacyPreferencesControllerProvider.future);
      if (!prefs.shareActivityData) {
        debugPrint('$_hcConnTag · sync → shareActivityData disabled');
        return;
      }
    } catch (e) {
      debugPrint('$_hcConnTag · sync → could not read privacy preferences: $e');
      return;
    }

    await syncController.sync();
  }

  // Synchronize when the app opens (first watch of this provider).
  scheduleMicrotask(sync);

  // Synchronize when the app returns to the foreground.
  final lifecycle = AppLifecycleListener(onResume: sync);
  ref.onDispose(() {
    active = false;
    lifecycle.dispose();
  });
});

/// Streams the last successful activity synchronization timestamp for [uid].
///
/// Reads from the `activity_sync_state/metadata` document written by
/// `healthDataSyncController.sync()` after a successful real-data sync.
/// Returns `null` when no successful synchronization has occurred yet.
final healthDataLastSyncProvider =
    StreamProvider.family<DateTime?, String>((ref, uid) {
  final firestore = ref.watch(firestoreProvider);
  return firestore
      .collection('client_records')
      .doc(uid)
      .collection('activity_sync_state')
      .doc('metadata')
      .snapshots()
      .map((snapshot) {
        if (!snapshot.exists) return null;
        final timestamp = snapshot.get('last_successful_sync');
        if (timestamp == null) return null;
        return timestamp is Timestamp ? timestamp.toDate() : null;
      });
});

/// Whether background reads are supported by the installed Health Connect
/// version on this device.
///
/// Returns `false` when Health Connect is unavailable, the feature is not
/// supported, or the platform call fails.
final healthConnectBackgroundReadSupportedProvider =
    FutureProvider<bool>((ref) async {
  final service = HealthConnectService();
  return service.isBackgroundReadSupported();
});

/// The current background-read permission status for Health Connect data.
///
/// Returns a map with `granted` and `denied` lists of permission
/// descriptions. When `granted` is non-empty, background reads are permitted.
final healthConnectBackgroundReadPermissionProvider =
    FutureProvider<Map<String, List<String>>>((ref) async {
  final service = HealthConnectService();
  return service.getBackgroundReadPermissionStatus();
});

/// Holds the last successfully loaded activity records so they can be
/// displayed when a subsequent Health Connect read fails.
///
/// [HealthDataResult] instances with data and no error are cached. Results
/// with errors or no data never replace a cached result, so previous activity
/// data is never lost by a failed refresh.
class HealthDataCache extends Notifier<HealthDataResult?> {
  @override
  HealthDataResult? build() => null;

  /// Stores [result] only when it contains data and no error.
  void update(HealthDataResult result) {
    if (!result.hasError && result.hasData) {
      state = result;
    }
  }

  /// Clears the cached result (for example, when the client disconnects).
  void clear() {
    state = null;
  }
}

/// Cache of the last successful activity records read from Health Connect.
final healthDataCacheProvider =
    NotifierProvider<HealthDataCache, HealthDataResult?>(
  HealthDataCache.new,
);

/// Reads activity data from Health Connect, falling back to the last
/// successfully cached result when the read fails.
///
/// When [healthDataRecordsProvider] succeeds, its result is cached and
/// returned. When it fails but a cached result exists, the cached records are
/// returned with [HealthDataResult.hasError] set to true and [error] carrying
/// the failure message, so the UI can display previous data alongside a retry
/// option. When there is no cache, the error result is returned unchanged.
final healthDataRecordsResilientProvider =
    FutureProvider<HealthDataResult>((ref) async {
  final current = await ref.watch(healthDataRecordsProvider.future);

  if (!current.hasError) {
    ref.read(healthDataCacheProvider.notifier).update(current);
    return current;
  }

  final cache = ref.read(healthDataCacheProvider);
  if (cache != null && cache.hasData) {
    return HealthDataResult(
      records: cache.records,
      hasError: true,
      error: current.error,
      isLoading: false,
    );
  }

  return current;
});

/// Method channel for scheduling background activity synchronization work.
///
/// Communicates with the native Android side to enqueue/cancel WorkManager
/// periodic work and to read/write the `shareActivityData` preference in
/// Android SharedPreferences (used by the background worker).
final _activitySyncWorkerChannel = MethodChannel('fitnep/activity_sync_worker');

/// Whether background activity synchronization work is scheduled.
///
/// This provider does not persist across app restarts; scheduling is
/// re-established in `FitNepApp.build` whenever a signed-in client is
/// detected.
final backgroundSyncScheduledProvider = Provider<bool>((ref) {
  // Initial value is false; scheduling happens imperatively via
  // [scheduleBackgroundSync] / [cancelBackgroundSync].
  return false;
});

/// Schedules periodic background activity synchronization work.
///
/// Requires a [uid] matching the authenticated client. The work runs every
/// 15 minutes (minimum WorkManager periodic interval) with a network
/// constraint.
Future<void> scheduleBackgroundSync(String uid) async {
  await _activitySyncWorkerChannel.invokeMethod(
    'scheduleBackgroundSync',
    <String, dynamic>{'uid': uid},
  );
}

/// Cancels all periodic background activity synchronization work.
Future<void> cancelBackgroundSync() async {
  await _activitySyncWorkerChannel.invokeMethod('cancelBackgroundSync');
}

/// Reads the `shareActivityData` preference from Android SharedPreferences.
///
/// This is used by the background worker to verify that sharing remains
/// enabled during every execution.
Future<bool> getShareActivityData() async {
  final result = await _activitySyncWorkerChannel.invokeMethod<bool>(
    'getShareActivityData',
  );
  return result ?? false;
}

/// Writes the `shareActivityData` preference to Android SharedPreferences.
///
/// Called from the UI when the client changes their activity-data sharing
/// choice, so the background worker can read it during execution.
Future<void> setShareActivityData(bool enabled) async {
  await _activitySyncWorkerChannel.invokeMethod(
    'setShareActivityData',
    <String, dynamic>{'enabled': enabled},
  );
}
