import 'package:fitnep/authentication/models/privacy_preferences.dart';
import 'package:fitnep/authentication/data/privacy_preferences_repository.dart';

/// The activity-sharing choice without a server, for tests only.
class ActivitySharingChoice implements PrivacyPreferencesRepository {
  ActivitySharingChoice({this.shared = false});

  bool shared;
  final changes = <(PrivacySharingCategory, bool)>[];

  /// Thrown by the next load.
  Object? nextError;

  @override
  Future<PrivacyPreferences> loadPreferences() async {
    if (nextError case final error?) {
      nextError = null;
      throw error;
    }
    return PrivacyPreferences(shareActivityData: shared);
  }

  @override
  Future<PrivacyPreferences> setSharing(
    PrivacySharingCategory category,
    bool enabled,
  ) async {
    changes.add((category, enabled));
    if (category == PrivacySharingCategory.activityData) shared = enabled;
    return PrivacyPreferences(shareActivityData: shared);
  }
}
