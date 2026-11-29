import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/onboarding/client_onboarding_repository.dart';
import '../../model/onboarding/client_onboarding_status.dart';

final clientOnboardingControllerProvider = NotifierProvider.autoDispose
    .family<ClientOnboardingController, AsyncValue<void>, String>(
      ClientOnboardingController.new,
    );

class ClientOnboardingController extends Notifier<AsyncValue<void>> {
  ClientOnboardingController(this._clientId);

  final String _clientId;

  @override
  AsyncValue<void> build() => const AsyncData(null);

  Future<ClientOnboardingStatus?> save({
    required ClientOnboardingStatus status,
    double? heightCm,
    double? weightKg,
  }) async {
    if (state.isLoading) return null;
    state = const AsyncLoading();
    try {
      final saved = await ref
          .read(clientOnboardingRepositoryProvider)
          .save(
            _clientId,
            status: status,
            heightCm: heightCm,
            weightKg: weightKg,
          );
      if (!ref.mounted) return null;
      state = const AsyncData(null);
      return saved;
    } catch (error, stackTrace) {
      if (ref.mounted) state = AsyncError(error, stackTrace);
      return null;
    }
  }

  void clearError() {
    if (state.hasError) state = const AsyncData(null);
  }
}
