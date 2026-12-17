import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_bmi_check_in.dart';
import '../../model/client/client_health_measurements.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/client_profile_repository.dart';
import '../authorization/authorization_refresh.dart';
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

final clientHealthSnapshotProvider = FutureProvider.autoDispose
    .family<ClientHealthSnapshot, String>((ref, uid) async {
      final (history, setup, profile) = await (
        AsyncValue.guard(
          () => ref.watch(clientWeightHistoryProvider(uid).future),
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

/// The client's weight history, oldest first. Each submitted intake version
/// with a weight contributes one entry; nothing here writes data.
final clientWeightHistoryProvider = FutureProvider.autoDispose
    .family<List<WeightEntry>, String>((ref, uid) async {
      ref.watch(authorizationEpochProvider);
      final rows = await ref
          .watch(authorizationRepositoryProvider)
          .all('clients/${Uri.encodeComponent(uid)}/weight-history', 'records');
      final entries = <WeightEntry>[
        for (final row in rows) ?WeightEntry.fromJson(row),
      ]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
      return entries;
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
