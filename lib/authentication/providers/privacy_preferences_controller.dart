import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/api_client_provider.dart';
import '../data/privacy_preferences_repository_impl.dart';
import '../models/privacy_preferences.dart';
import '../../client/models/meal_photo.dart';
import '../data/privacy_preferences_repository.dart';
import '../../client/providers/meal_photo_queue_controller.dart';
import '../../account/providers/route_session.dart';
import '../../account/models/role_permissions.dart';

final privacyPreferencesRepositoryProvider =
    Provider.autoDispose<PrivacyPreferencesRepository>((ref) {
      final session = ref.watch(routeSessionProvider).requireValue;
      if (session == null ||
          (session.role != null && session.role != FitNepRole.client)) {
        throw StateError('Privacy preferences require a client account.');
      }
      return PrivacyPreferencesRepositoryImpl(
        ref.watch(apiClientProvider),
        session.uid,
      );
    });

final privacyPreferencesControllerProvider =
    AsyncNotifierProvider.autoDispose<
      PrivacyPreferencesController,
      PrivacyPreferences
    >(PrivacyPreferencesController.new, retry: (retryCount, error) => null);

class PrivacyPreferencesController extends AsyncNotifier<PrivacyPreferences> {
  @override
  Future<PrivacyPreferences> build() async {
    final repository = ref.watch(privacyPreferencesRepositoryProvider);
    final preferences = await repository.loadPreferences();
    if (preferences.shareMealPhotos &&
        ref.mounted &&
        identical(ref.read(privacyPreferencesRepositoryProvider), repository)) {
      _resumeMealPhotoUploads();
    }
    return preferences;
  }

  Future<void> setSharing(PrivacySharingCategory category, bool enabled) async {
    final repository = ref.read(privacyPreferencesRepositoryProvider);
    final saved = await repository.setSharing(category, enabled);
    if (ref.mounted &&
        identical(ref.read(privacyPreferencesRepositoryProvider), repository)) {
      state = AsyncData(saved);
      if (category == PrivacySharingCategory.mealPhotos &&
          saved.shareMealPhotos) {
        _resumeMealPhotoUploads();
      }
    }
  }

  void _resumeMealPhotoUploads() {
    final session = ref.read(routeSessionProvider).asData?.value;
    if (session == null || session.role != FitNepRole.client) return;
    unawaited(
      ref
          .read(mealPhotoQueueControllerProvider(session.uid).notifier)
          .resumeSharingBlocked()
          .onError<MealPhotoFailure>((_, _) {
            // A local queue failure must not invalidate the saved setting.
          }),
    );
  }
}
