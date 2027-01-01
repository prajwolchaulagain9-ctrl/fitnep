import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'client_onboarding_repository.dart';
import 'client_onboarding_status.dart';
import 'onboarding_journey.dart';
import '../shared/data/authorization_repository.dart';

final clientOnboardingProgressProvider = FutureProvider.autoDispose
    .family<ClientOnboardingProgress, String>(
      (ref, uid) => ref.watch(clientOnboardingRepositoryProvider).load(uid),
      retry: (_, _) => null,
    );

final clientOnboardingStatusProvider = FutureProvider.autoDispose
    .family<ClientOnboardingStatus, String>((ref, uid) async {
      final progress = await ref.watch(
        clientOnboardingProgressProvider(uid).future,
      );
      return progress.status;
    }, retry: (_, _) => null);

final clientOnboardingJourneyProvider = FutureProvider.autoDispose
    .family<ClientOnboardingJourney, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('onboarding/me');
      return ClientOnboardingJourney.fromJson(response['onboarding']);
    }, retry: (_, _) => null);

final assignedOnboardingJourneyProvider = FutureProvider.autoDispose
    .family<ClientOnboardingJourney, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('clients/${Uri.encodeComponent(clientId)}/onboarding');
      return ClientOnboardingJourney.fromJson(response['onboarding']);
    }, retry: (_, _) => null);
