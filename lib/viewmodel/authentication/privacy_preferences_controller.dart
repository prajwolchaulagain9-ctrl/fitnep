import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../view/routes/route_access_gate.dart';
import '../../repo/shared/api_client_provider.dart';
import '../../repo/authentication/privacy_preferences_repository_impl.dart';
import '../../model/authentication/privacy_preferences.dart';
import '../../repo/authentication/privacy_preferences_repository.dart';

final privacyPreferencesRepositoryProvider =
    Provider.autoDispose<PrivacyPreferencesRepository>((ref) {
      final session = ref.watch(routeSessionProvider).requireValue;
      if (session == null ||
          (session.role != null && session.role != FitNepRole.client)) {
        throw StateError('Privacy preferences require a client account.');
      }
      return PrivacyPreferencesRepositoryImpl(ref.watch(apiClientProvider));
    });

final privacyPreferencesControllerProvider =
    AsyncNotifierProvider.autoDispose<
      PrivacyPreferencesController,
      PrivacyPreferences
    >(PrivacyPreferencesController.new, retry: (retryCount, error) => null);

class PrivacyPreferencesController extends AsyncNotifier<PrivacyPreferences> {
  @override
  Future<PrivacyPreferences> build() {
    return ref.watch(privacyPreferencesRepositoryProvider).loadPreferences();
  }

  Future<void> setSharing(PrivacySharingCategory category, bool enabled) async {
    final repository = ref.read(privacyPreferencesRepositoryProvider);
    final saved = await repository.setSharing(category, enabled);
    if (ref.mounted &&
        identical(ref.read(privacyPreferencesRepositoryProvider), repository)) {
      state = AsyncData(saved);
    }
  }
}
