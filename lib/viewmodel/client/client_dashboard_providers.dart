import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_bmi_check_in.dart';
import '../../model/client/client_health_measurements.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/client_profile_repository.dart';
import '../authorization/authorization_refresh.dart';
import '../onboarding/client_onboarding_providers.dart';

export '../../model/client/weight_progress.dart' show WeightEntry;

/// The signed-in client's own profile (name, date of birth). Read-only here.
final ownClientProfileProvider = FutureProvider.autoDispose
    .family<ClientProfile, String>(
      (ref, uid) => ref.watch(clientProfileRepositoryProvider).load(uid),
      retry: (_, _) => null,
    );

/// Whole years between an ISO `yyyy-mm-dd` birth date and [today].
int? ageFromBirthDate(String birthDate, DateTime today) {
  final born = DateTime.tryParse(birthDate);
  if (born == null || born.isAfter(today)) return null;
  var age = today.year - born.year;
  if (today.month < born.month ||
      (today.month == born.month && today.day < born.day)) {
    age--;
  }
  return age;
}

final clientHealthSnapshotProvider = FutureProvider.autoDispose
    .family<ClientHealthSnapshot, String>((ref, uid) async {
      final (history, setup, profile) = await (
        AsyncValue.guard(
          () => ref.watch(clientMeasurementHistoryProvider(uid).future),
        ),
        AsyncValue.guard(
          () => ref.watch(clientOnboardingProgressProvider(uid).future),
        ),
        AsyncValue.guard(() => ref.watch(ownClientProfileProvider(uid).future)),
      ).wait;
      final birthDate = profile.value?.fields.birthDate;
      return ClientHealthSnapshot.fromSaved(
        history: history.value ?? const [],
        setup: history.hasError ? setup.requireValue : setup.value,
        age: birthDate == null
            ? null
            : ageFromBirthDate(birthDate, nepalWallClock(DateTime.now())),
      );
    }, retry: (_, _) => null);

/// Measurements from health intakes and BMI check-ins, oldest first.
final clientMeasurementHistoryProvider = FutureProvider.autoDispose
    .family<List<MeasurementEntry>, String>((ref, uid) async {
      ref.watch(authorizationEpochProvider);
      final rows = await ref
          .watch(authorizationRepositoryProvider)
          .all('clients/${Uri.encodeComponent(uid)}/weight-history', 'records');
      final entries = <MeasurementEntry>[
        for (final row in rows) ?MeasurementEntry.fromJson(row),
      ]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
      return entries;
    }, retry: (_, _) => null);

final clientWeightHistoryProvider = FutureProvider.autoDispose
    .family<List<WeightEntry>, String>((ref, uid) async {
      final entries = await ref.watch(
        clientMeasurementHistoryProvider(uid).future,
      );
      return [
        for (final entry in entries)
          if (entry.weightKg case final weight?)
            WeightEntry(
              weightKg: weight,
              heightCm: entry.heightCm,
              recordedAt: entry.recordedAt,
            ),
      ];
    }, retry: (_, _) => null);

final clientBmiCheckInProvider = FutureProvider.autoDispose
    .family<ClientBmiCheckIn?, String>((ref, uid) async {
      ref.watch(authorizationEpochProvider);
      final repository = ref.watch(authorizationRepositoryProvider);
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      final data = await repository.request(
        'clients/${Uri.encodeComponent(uid)}/bmi-check-in-schedule',
      );
      return ClientBmiCheckIn.fromJson(data);
    }, retry: (_, _) => null);

final saveClientBmiCheckInProvider = Provider((ref) {
  return ({
    required String clientId,
    required DateTime dueAt,
    required double weightKg,
    double? heightCm,
  }) async {
    final cycle = nepalWallClock(dueAt).toIso8601String().substring(0, 10);
    await ref
        .read(authorizationRepositoryProvider)
        .request(
          'clients/${Uri.encodeComponent(clientId)}/bmi-check-ins/$cycle',
          method: 'PUT',
          data: {'weight_kg': weightKg, 'height_cm': ?heightCm},
        );
    if (!ref.mounted) return;
    ref.invalidate(clientBmiCheckInProvider(clientId));
    ref.invalidate(clientMeasurementHistoryProvider(clientId));
  };
});
