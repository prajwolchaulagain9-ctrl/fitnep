import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../../model/onboarding/client_onboarding_status.dart';
import '../../repo/authorization/authorization_repository.dart';

final clientOnboardingProgressProvider = FutureProvider.autoDispose
    .family<ClientOnboardingProgress, String>((ref, uid) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('profile/me');
      if (response['account'] case {'id': final String id} when id == uid) {
        return ClientOnboardingProgress.fromJson(response['onboarding']);
      }
      throw const AuthorizationFailure(
        'Your session ended. Please sign in again.',
      );
    }, retry: (_, _) => null);

final clientOnboardingStatusProvider = FutureProvider.autoDispose
    .family<ClientOnboardingStatus, String>((ref, uid) async {
      final progress = await ref.watch(
        clientOnboardingProgressProvider(uid).future,
      );
      return progress.status;
    }, retry: (_, _) => null);
