import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/water_intake.dart';
import '../authorization/authorization_repository.dart';

abstract class WaterIntakeRepository {
  Future<WaterIntakeDay> logWaterIntake(String clientId, String date, int amountMl);
  Future<WaterIntakeDay> readWaterIntake(String clientId, String date);
  Future<List<WaterIntakeHistoryDay>> readWaterIntakeHistory(
    String clientId,
    String fromDate,
    String toDate,
  );
}

class DefaultWaterIntakeRepository implements WaterIntakeRepository {
  DefaultWaterIntakeRepository(this._authorizationRepository);

  final AuthorizationRepository _authorizationRepository;

  @override
  Future<WaterIntakeDay> logWaterIntake(
    String clientId,
    String date,
    int amountMl,
  ) async {
    final response = await _authorizationRepository.request(
      'clients/${Uri.encodeComponent(clientId)}/water-intake',
      method: 'POST',
      data: {'date': date, 'amount_ml': amountMl},
    );
    return WaterIntakeDay.fromJson(response['data']);
  }

  @override
  Future<WaterIntakeDay> readWaterIntake(String clientId, String date) async {
    final response = await _authorizationRepository.request(
      'clients/${Uri.encodeComponent(clientId)}/water-intake?date=${Uri.encodeComponent(date)}',
    );
    return WaterIntakeDay.fromJson(response['data']);
  }

  @override
  Future<List<WaterIntakeHistoryDay>> readWaterIntakeHistory(
    String clientId,
    String fromDate,
    String toDate,
  ) async {
    final response = await _authorizationRepository.request(
      'clients/${Uri.encodeComponent(clientId)}/water-intake?from=${Uri.encodeComponent(fromDate)}&to=${Uri.encodeComponent(toDate)}',
    );
    return (response['data'] as List?)
        ?.map((e) => WaterIntakeHistoryDay.fromJson(e as Map<String, dynamic>))
        .toList(growable: false) ??
        [];
  }
}

final waterIntakeRepositoryProvider = Provider<WaterIntakeRepository>(
  (ref) => DefaultWaterIntakeRepository(ref.read(authorizationRepositoryProvider)),
);
