import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../authorization/authorization_repository.dart';
import '../../model/onboarding/client_onboarding_status.dart';

final clientOnboardingRepositoryProvider = Provider<ClientOnboardingRepository>(
  (ref) =>
      ClientOnboardingRepository(ref.watch(authorizationRepositoryProvider)),
);

class ClientOnboardingRepository {
  const ClientOnboardingRepository(this._authorization);

  final AuthorizationRepository _authorization;

  Future<ClientOnboardingProgress> load(String clientId) async {
    final response = await _authorization.request('profile/me');
    if (response['account'] case {'id': final String id} when id == clientId) {
      return ClientOnboardingProgress.fromJson(response['onboarding']);
    }
    throw const AuthorizationFailure(
      'Your session ended. Please sign in again.',
    );
  }

  Future<ClientOnboardingStatus> save(
    String clientId, {
    required ClientOnboardingStatus status,
    double? heightCm,
    double? weightKg,
  }) async {
    final response = await _authorization.request(
      'profile/me/onboarding',
      method: 'PUT',
      data: {
        'expected_client_id': clientId,
        'status': switch (status) {
          ClientOnboardingStatus.pending => 'draft',
          ClientOnboardingStatus.skipped => 'skipped',
          ClientOnboardingStatus.completed => 'completed',
        },
        'heightCm': ?heightCm,
        'weightKg': ?weightKg,
      },
    );
    final saved = ClientOnboardingProgress.fromJson(response['onboarding']);
    if (saved.status.index < status.index) {
      throw const FormatException('Unexpected onboarding status.');
    }
    return saved.status;
  }
}
