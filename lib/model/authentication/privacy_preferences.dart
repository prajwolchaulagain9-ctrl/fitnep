import 'package:flutter/foundation.dart';

enum PrivacySharingCategory {
  nutritionRecords,
  mealAdherence,
  mealPhotos,
  progressPhotos,
  activityData,

  /// Support Chat text communication with assigned support staff
  /// (`share_support_chat`). Turning it off never deletes chat history.
  supportChat,
}

/// The client's choices for sharing records with their current assigned team.
///
/// Sharing is disabled by default and can be enabled only by the client.
class PrivacyPreferences {
  const PrivacyPreferences({
    this.shareNutritionRecords = false,
    this.shareMealAdherence = false,
    this.shareMealPhotos = false,
    this.shareProgressPhotos = false,
    this.shareActivityData = false,
    this.shareSupportChat = false,
    this.mealAdherenceExcludedMemberIds = const [],
  });

  static const defaults = PrivacyPreferences();

  final bool shareNutritionRecords;
  final bool shareMealAdherence;
  final bool shareMealPhotos;
  final bool shareProgressPhotos;
  final bool shareActivityData;
  final bool shareSupportChat;
  final List<String> mealAdherenceExcludedMemberIds;

  bool isShared(PrivacySharingCategory category) => switch (category) {
    PrivacySharingCategory.nutritionRecords => shareNutritionRecords,
    PrivacySharingCategory.mealAdherence => shareMealAdherence,
    PrivacySharingCategory.mealPhotos => shareMealPhotos,
    PrivacySharingCategory.progressPhotos => shareProgressPhotos,
    PrivacySharingCategory.activityData => shareActivityData,
    PrivacySharingCategory.supportChat => shareSupportChat,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PrivacyPreferences &&
            other.shareNutritionRecords == shareNutritionRecords &&
            other.shareMealAdherence == shareMealAdherence &&
            other.shareMealPhotos == shareMealPhotos &&
            other.shareProgressPhotos == shareProgressPhotos &&
            other.shareActivityData == shareActivityData &&
            other.shareSupportChat == shareSupportChat &&
            listEquals(
              other.mealAdherenceExcludedMemberIds,
              mealAdherenceExcludedMemberIds,
            );
  }

  @override
  int get hashCode => Object.hash(
    shareNutritionRecords,
    shareMealAdherence,
    shareMealPhotos,
    shareProgressPhotos,
    shareActivityData,
    shareSupportChat,
    Object.hashAll(mealAdherenceExcludedMemberIds),
  );
}
