import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/health_assessment/client_intake_form.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/client_profile_repository.dart';
import '../onboarding/client_onboarding_providers.dart';

/// The signed-in client's own profile (name, date of birth). Read-only here.
final ownClientProfileProvider = FutureProvider.autoDispose
    .family<ClientProfile, String>(
      (ref, uid) => ref.watch(clientProfileRepositoryProvider).load(uid),
      retry: (_, _) => null,
    );

/// The first word of a full name, or null when no name is stored.
String? firstNameOf(String fullName) {
  final trimmed = fullName.trim();
  if (trimmed.isEmpty) return null;
  return trimmed.split(RegExp(r'\s+')).first;
}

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

/// Height, weight and BMI the client recorded during account setup.
class ClientHealthSnapshot {
  const ClientHealthSnapshot({this.heightCm, this.weightKg, this.age});

  final double? heightCm;
  final double? weightKg;
  final int? age;

  bool get hasMeasurements => heightCm != null && weightKg != null;

  BmiAssessment? get bmi => bmiFor(weightKg);

  /// BMI for [weight] using the recorded height (height rarely changes, so a
  /// newer weight from an intake version can be combined with it).
  BmiAssessment? bmiFor(double? weight) {
    final height = heightCm;
    if (height == null || weight == null || height <= 0) return null;
    final metres = height / 100;
    final value = (10 * (weight / (metres * metres))).round() / 10;
    return bmiAssessmentFor(value, age: age);
  }
}

final clientHealthSnapshotProvider = FutureProvider.autoDispose
    .family<ClientHealthSnapshot, String>((ref, uid) async {
      final progress = await ref.watch(
        clientOnboardingProgressProvider(uid).future,
      );
      int? age;
      try {
        final profile = await ref.watch(ownClientProfileProvider(uid).future);
        age = ageFromBirthDate(
          profile.fields.birthDate,
          nepalWallClock(DateTime.now()),
        );
      } catch (_) {
        // BMI still shows; only the age-based category needs the profile.
      }
      return ClientHealthSnapshot(
        heightCm: progress.heightCm?.toDouble(),
        weightKg: progress.weightKg?.toDouble(),
        age: age,
      );
    }, retry: (_, _) => null);

/// One weight taken from a submitted intake version.
class WeightEntry {
  const WeightEntry({required this.weightKg, required this.recordedAt});

  final double weightKg;
  final DateTime recordedAt;
}

/// The client's weight history, oldest first. Each submitted intake version
/// with a weight contributes one entry; nothing here writes data.
final clientWeightHistoryProvider = FutureProvider.autoDispose
    .family<List<WeightEntry>, String>((ref, uid) async {
      final rows = await ref
          .watch(authorizationRepositoryProvider)
          .all('clients/${Uri.encodeComponent(uid)}/weight-history', 'records');
      final entries = <WeightEntry>[
        for (final row in rows)
          if (row['details'] case {'weight_kg': final num weight})
            if (DateTime.tryParse(row['recorded_at'] as String? ?? '')
                case final recordedAt?)
              WeightEntry(
                weightKg: weight.toDouble(),
                recordedAt: recordedAt.toUtc(),
              ),
      ]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
      return entries;
    }, retry: (_, _) => null);
