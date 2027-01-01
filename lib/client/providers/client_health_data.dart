import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/role_permissions.dart';
import '../models/health_data_record.dart';
import '../../shared/app_config.dart';
import '../data/health_connection_store.dart';
import '../data/health_data_repository.dart';
import '../../authentication/providers/authentication_controller.dart';
import '../../account/providers/account_session.dart';
import '../data/health_connect_repository.dart';
import '../data/health_connect_service.dart';
import 'health_data_sync_controller.dart';

export '../data/health_connect_service.dart'
    show HealthConnectStatus, HealthPermission;

/// The signed-in, active client whose phone data this may be. Null for every
/// other role and while the account is unknown.
final healthDataOwnerProvider = Provider<String?>((ref) {
  final uid = ref.watch(
    authenticationStateProvider.select((state) => state.value?.uid),
  );
  return uid == null
      ? null
      : ref.watch(
          accountSessionProvider.select((state) {
            final account = state.hasError ? null : state.value;
            return account?.id == uid &&
                    account!.isActive &&
                    account.role == FitNepRole.client
                ? uid
                : null;
          }),
        );
});

/// Whether the signed-in client has connected Health Connect on this phone.
///
/// Connected needs both Android's permission and this client's own choice,
/// which is remembered per account. So a disconnection survives a restart, and
/// another client on the same phone starts without a connection.
final clientHealthDataConnectedProvider =
    NotifierProvider<HealthDataConnection, HealthConnectStatus>(
      HealthDataConnection.new,
    );

/// Exactly what FitNep may read now. Empty without a connection.
final healthPermissionsProvider = Provider<Set<HealthPermission>>((ref) {
  final status = ref.watch(clientHealthDataConnectedProvider);
  return status.isConnected
      ? ref.read(clientHealthDataConnectedProvider.notifier)._allowed
      : const {};
});

class HealthDataConnection extends Notifier<HealthConnectStatus> {
  /// Raised by every change, so an older check can never overwrite a newer one.
  int _turn = 0;

  Set<HealthPermission> _allowed = const {};
  bool _allowedChanged = false;

  /// The permission request that is open now. Android shows only one.
  Future<HealthConnectStatus>? _request;

  HealthConnectStatus _apply(HealthConnectAccess access) {
    _allowedChanged = !setEquals(_allowed, access.allowed);
    _allowed = access.allowed;
    return state = access.status;
  }

  /// Another permission is news too: one partial status can follow another.
  @override
  bool updateShouldNotify(
    HealthConnectStatus previous,
    HealthConnectStatus next,
  ) => previous != next || _allowedChanged;

  @override
  HealthConnectStatus build() {
    final uid = ref.watch(healthDataOwnerProvider);
    ref.onDispose(() => _turn++);
    if (uid == null) return HealthConnectStatus.notRequested;
    // The permission can change in Health Connect while the app is away.
    final lifecycle = AppLifecycleListener(
      onResume: () => unawaited(refreshStatus()),
    );
    ref.onDispose(lifecycle.dispose);
    unawaited(Future(refreshStatus));
    return HealthConnectStatus.notRequested;
  }

  HealthConnectService get _service => ref.read(healthConnectServiceProvider);
  HealthConnectionStore get _store => ref.read(healthConnectionStoreProvider);

  /// Looks up the choice and the permission again. Asks the client nothing.
  Future<void> refreshStatus() async {
    if (!ref.mounted) return;
    final uid = ref.read(healthDataOwnerProvider);
    if (uid == null) return;
    final turn = _turn;
    HealthConnectAccess access;
    var refused = false;
    try {
      access = await _service.getAccess();
      refused = access.status == HealthConnectStatus.notRequested;
      if (access.status.isConnected ||
          access.status == HealthConnectStatus.error) {
        final choice = await _store.read(uid);
        // Also when a disconnection could not be saved.
        if (choice?.connected != true || ref.read(healthDataPausedProvider)) {
          access = (
            status: HealthConnectStatus.notRequested,
            allowed: const {},
          );
        }
      }
    } catch (_) {
      access = (status: HealthConnectStatus.error, allowed: const {});
    }
    if (!ref.mounted || turn != _turn) return;
    // Keep saying that the permission was refused until something is allowed.
    if (refused && state == HealthConnectStatus.denied) return;
    _apply(access);
  }

  /// Asks for the permissions, or for the missing ones when already connected.
  /// Only after the client chose to. A second call while Android is asking gets
  /// the same answer. A failed request does not end a working connection.
  Future<HealthConnectStatus> connect() =>
      _request ??= _connect().whenComplete(() => _request = null);

  Future<HealthConnectStatus> _connect() async {
    final uid = ref.read(healthDataOwnerProvider);
    if (uid == null) return state;
    final turn = ++_turn;
    var access = await _service.requestPermissions();
    if (!ref.mounted || turn != _turn) return access.status;
    if (access.status.isConnected) {
      try {
        await _store.setConnected(uid, connected: true);
      } catch (_) {
        // An earlier choice to connect is still saved.
        if (!state.isConnected) {
          access = (status: HealthConnectStatus.error, allowed: const {});
        }
      }
      if (!ref.mounted || turn != _turn) return access.status;
    }
    _turn++;
    if (access.status == HealthConnectStatus.error && state.isConnected) {
      return access.status;
    }
    ref.read(healthDataPausesProvider.notifier).resume(uid);
    return _apply(access);
  }

  /// Stops reading and sending at once, for this account and after a restart
  /// too. Deletes nothing on the server and leaves Android's permission as it
  /// is; the client can remove that in Health Connect. Throws when the choice
  /// could not be saved; reading has still stopped until the app restarts.
  Future<void> disconnect() async {
    _turn++;
    final uid = ref.read(healthDataOwnerProvider);
    if (uid != null) ref.read(healthDataPausesProvider.notifier).pause(uid);
    _apply((status: HealthConnectStatus.notRequested, allowed: const {}));
    if (uid != null) await _store.setConnected(uid, connected: false);
  }
}

/// Selects the mock or production health-data repository based on
/// [AppConfig.healthDataMockEnabled]. Mock mode is opt-in and disabled by
/// default so mock data never appears in production unless explicitly enabled.
final healthDataRepositoryProvider = Provider<HealthDataRepository>((ref) {
  if (AppConfig.healthDataMockEnabled) {
    return const MockHealthDataRepository();
  }
  return HealthConnectHealthDataRepository(
    ref.watch(healthConnectServiceProvider),
    ref.watch(clientHealthDataConnectedProvider),
  );
});

/// Steps, activity minutes, distance and active calories from the selected
/// repository; never mock and real records together. Read again when the app is opened again. Nothing is read
/// after the client disconnected.
final healthDataRecordsProvider = FutureProvider.autoDispose<HealthDataResult>((
  ref,
) async {
  if (ref.watch(healthDataPausedProvider)) {
    return const HealthDataResult(
      records: [],
      hasError: true,
      error: 'Health data is disconnected.',
    );
  }
  final lifecycle = AppLifecycleListener(
    onResume: () {
      if (ref.mounted) ref.invalidateSelf();
    },
  );
  // A page may refresh this while Flutter is still telling every listener that
  // the app is back; a listener disposed at once would then fail.
  ref.onDispose(() => scheduleMicrotask(lifecycle.dispose));
  return ref.watch(healthDataRepositoryProvider).getStepsAndActivity();
});

/// The last successful reading, to show beside the error when a newer one
/// fails. Kept only in memory, and forgotten when the client, the connection or
/// a permission changes.
final lastHealthRecordsProvider =
    NotifierProvider.autoDispose<LastHealthRecords, List<HealthDataRecord>>(
      LastHealthRecords.new,
    );

class LastHealthRecords extends Notifier<List<HealthDataRecord>> {
  @override
  List<HealthDataRecord> build() {
    ref.watch(healthDataOwnerProvider);
    ref.watch(healthPermissionsProvider);
    ref.watch(healthDataPausedProvider);
    ref.listen(healthDataRecordsProvider, (_, reading) {
      if (_successful(reading) case final records?) state = records;
    });
    return _successful(ref.read(healthDataRecordsProvider)) ?? const [];
  }

  static List<HealthDataRecord>? _successful(
    AsyncValue<HealthDataResult> reading,
  ) => switch (reading.value) {
    final result? when !reading.isLoading && !result.hasError => result.records,
    _ => null,
  };
}

/// Today's health data in Nepal, as it may be shown now.
/// Follows [healthDataRecordsProvider], so refreshing that one refreshes this
/// one. A failed reading is an error, never a day without steps. After the
/// connection or a permission changed, the older reading is not shown again.
final healthDataTodayProvider = Provider<AsyncValue<HealthDataToday>>((ref) {
  final connected = ref.watch(
    clientHealthDataConnectedProvider.select((status) => status.isConnected),
  );
  final reading = ref.watch(healthDataRecordsProvider);
  return reading.when(
    loading: () => const AsyncLoading(),
    error: AsyncError.new,
    data: (result) {
      final today = HealthDataToday.fromRecords(result.records);
      // Without a connection nothing was read, so nothing failed.
      final failed = connected && result.hasError;
      if (reading.isLoading && (failed || !today.hasData)) {
        return const AsyncLoading();
      }
      return failed
          ? AsyncError(
              StateError(result.error ?? 'Could not read your health data.'),
              StackTrace.empty,
            )
          : AsyncData(today);
    },
  );
});
