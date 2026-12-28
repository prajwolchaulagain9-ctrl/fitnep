import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'health_connect_service.dart'
    show HealthConnectService, HealthConnectStatus;
export 'health_connect_service.dart' show HealthConnectStatus;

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
  Future<bool> isAvailable() async => _service.isAvailable();

  /// Query the system for the current permission status and update state.
  Future<HealthConnectStatus> refreshStatus() async {
    final status = await _service.getStatus();
    state = status;
    return status;
  }

  /// Request Health Connect permissions from the system.
  ///
  /// Only called after the client presses Continue on the explanation screen.
  Future<HealthConnectStatus> connect() async {
    final available = await _service.isAvailable();
    if (!available) {
      state = HealthConnectStatus.unavailable;
      return HealthConnectStatus.unavailable;
    }

    final status = await _service.requestPermissions();
    state = status;
    return status;
  }
}
