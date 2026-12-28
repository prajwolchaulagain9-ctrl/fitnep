import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the client's phone health data is connected to FitNep.
///
/// Part 1 of "Connect My Phone's Health Data": this is local UI state only.
/// There is no real Health Connect integration, no server sync and no
/// fabricated readings yet. The connect button toggles this state so the
/// screen can be tested; real permission handling comes in a later part.
class _HealthDataConnection extends Notifier<bool> {
  @override
  bool build() => false;

  /// Update the connection state and notify listeners.
  void setConnected(bool connected) => state = connected;
}

/// The signed-in client's phone health data connection state.
final clientHealthDataConnectedProvider =
    NotifierProvider<_HealthDataConnection, bool>(_HealthDataConnection.new);
