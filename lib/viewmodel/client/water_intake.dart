import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/water_intake.dart';
import '../../repo/client/water_intake_repository.dart';

/// Tracks water intake for a single day.
final waterIntakeDayProvider = FutureProvider.autoDispose
    .family<WaterIntakeDay, ({String clientId, String date})>((ref, arg) async {
      return ref.read(waterIntakeRepositoryProvider).readWaterIntake(
        arg.clientId,
        arg.date,
      );
    }, retry: (_, _) => null);

/// Tracks water intake history across a date range.
final waterIntakeHistoryProvider = FutureProvider.autoDispose
    .family<List<WaterIntakeHistoryDay>, ({
      String clientId,
      String fromDate,
      String toDate,
    })>((ref, arg) async {
      return ref.read(waterIntakeRepositoryProvider).readWaterIntakeHistory(
        arg.clientId,
        arg.fromDate,
        arg.toDate,
      );
    }, retry: (_, _) => null);

/// Logs a water intake entry for the current day.
final logWaterIntakeProvider = Provider((ref) {
  return ({
    required String clientId,
    required String date,
    required int amountMl,
  }) {
    return ref.read(waterIntakeRepositoryProvider).logWaterIntake(
      clientId,
      date,
      amountMl,
    );
  };
});
