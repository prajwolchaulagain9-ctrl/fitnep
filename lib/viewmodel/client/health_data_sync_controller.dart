import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'client_health_data.dart';

/// True while the signed-in client has disconnected health data since the app
/// started. Nothing is read then, not even mock data. Whether Health Connect is
/// connected at all is kept per account (`clientHealthDataConnectedProvider`).
final healthDataPausedProvider = Provider<bool>(
  (ref) => ref
      .watch(healthDataPausesProvider)
      .contains(ref.watch(healthDataOwnerProvider)),
);

/// The accounts that disconnected since the app started. One client's choice
/// never stops the readings of another client on the same phone.
final healthDataPausesProvider =
    NotifierProvider<HealthDataPauses, Set<String>>(HealthDataPauses.new);

class HealthDataPauses extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void pause(String uid) => state = {...state, uid};

  void resume(String uid) => state = {...state}..remove(uid);
}
