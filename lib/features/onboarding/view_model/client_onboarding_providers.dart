import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authorization/model/account.dart';
import '../../authorization/model/authorization_repository.dart';
import '../model/client_onboarding_status.dart';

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
