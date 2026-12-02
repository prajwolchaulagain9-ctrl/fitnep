import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/onboarding/client_onboarding_repository.dart';
import '../../model/onboarding/client_onboarding_status.dart';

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
