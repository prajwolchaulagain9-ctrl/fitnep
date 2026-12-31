import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../view/routes/route_access_gate.dart';
import '../../repo/shared/api_client_provider.dart';
import '../../repo/authentication/privacy_preferences_repository_impl.dart';
import '../../model/authentication/privacy_preferences.dart';
import '../../model/client/meal_photo.dart';
import '../../repo/authentication/privacy_preferences_repository.dart';
import '../client/meal_photo_queue_controller.dart';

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
    // Persist the activity-data sharing preference locally so the background
    // worker can read it during every execution.
    await _activitySyncWorkerChannel.invokeMethod(
      'setShareActivityData',
      <String, dynamic>{'enabled': preferences.shareActivityData},
    );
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
      // Persist the activity-data sharing preference locally so the background
      // worker can read it during every execution.
      if (category == PrivacySharingCategory.activityData) {
        await _activitySyncWorkerChannel.invokeMethod(
          'setShareActivityData',
          <String, dynamic>{'enabled': saved.shareActivityData},
        );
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

/// Method channel for persisting the activity-data sharing preference to
/// Android SharedPreferences, where the background worker can read it.
final _activitySyncWorkerChannel = MethodChannel('fitnep/activity_sync_worker');
