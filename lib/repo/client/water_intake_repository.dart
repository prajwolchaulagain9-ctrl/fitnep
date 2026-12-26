import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/water_intake.dart';
import '../authorization/authorization_repository.dart';

final waterIntakeRepositoryProvider = Provider<WaterIntakeRepository>(
  (ref) => WaterIntakeRepository(ref.watch(authorizationRepositoryProvider)),
);

/// Water tracking and the dietitian's target. The server owns every date, time
/// and total; the app only sends amounts and the ID of an entry to undo.
class WaterIntakeRepository {
  const WaterIntakeRepository(this._api);

  final AuthorizationRepository _api;

  String _water(String clientId) =>
      'clients/${Uri.encodeComponent(clientId)}/water-intake';

  String _target(String clientId) =>
      'dietitian/assigned-clients/${Uri.encodeComponent(clientId)}/water-target';

  Future<WaterIntakeToday> today(String clientId) async =>
      WaterIntakeToday.fromJson(await _api.request(_water(clientId)));

  /// Sending the same [requestId] again never adds the water twice.
  Future<WaterIntakeChange> add(
    String clientId, {
    required int amountMl,
    required String requestId,
  }) async => WaterIntakeChange.fromJson(
    await _api.request(
      _water(clientId),
      method: 'POST',
      data: {'amount_ml': amountMl, 'request_id': requestId},
    ),
  );

  Future<WaterIntakeChange> undo(String clientId, String entryId) async =>
      WaterIntakeChange.fromJson(
        await _api.request(
          '${_water(clientId)}/undo',
          method: 'POST',
          data: {'entry_id': entryId},
        ),
      );

  Future<WaterTargetSettings> target(String clientId) async =>
      WaterTargetSettings.fromJson(await _api.request(_target(clientId)));

  Future<WaterTargetSettings> saveTarget(
    String clientId, {
    required int targetMl,
    required int revision,
  }) async => WaterTargetSettings.fromJson(
    await _api.request(
      _target(clientId),
      method: 'PUT',
      data: {'target_ml': targetMl, 'revision': revision},
    ),
  );
}
