import 'package:dio/dio.dart';

import '../shared/api_client.dart';
import '../../model/authentication/privacy_preferences.dart';
import '../../model/shared/support_chat_text.dart';
import 'privacy_preferences_repository.dart';

class PrivacyPreferencesRepositoryImpl implements PrivacyPreferencesRepository {
  static const _endpoint = 'privacy/preferences';
  static const _fields = {
    PrivacySharingCategory.nutritionRecords: 'share_nutrition_records',
    PrivacySharingCategory.mealAdherence: 'share_meal_adherence',
    PrivacySharingCategory.mealPhotos: 'share_meal_photos',
    PrivacySharingCategory.progressPhotos: 'share_progress_photos',
    PrivacySharingCategory.activityData: 'share_activity_data',
    PrivacySharingCategory.supportChat: 'share_support_chat',
  };
  static const _chatConsentField = 'support_chat_consent_version';
  final ApiClient _apiClient;
  final String _clientId;

  const PrivacyPreferencesRepositoryImpl(this._apiClient, this._clientId);

  Options get _accountOptions =>
      Options(extra: {ApiClient.expectedAccountUid: _clientId});

  @override
  Future<PrivacyPreferences> loadPreferences() async {
    _ensureConfigured();
    final response = await _apiClient.dio.get<Object?>(
      _endpoint,
      options: _accountOptions,
    );
    return _decodePreferences(response.data);
  }

  @override
  Future<PrivacyPreferences> setSharing(
    PrivacySharingCategory category,
    bool enabled,
  ) async {
    _ensureConfigured();
    final response = await _apiClient.dio.patch<Object?>(
      _endpoint,
      data: {
        _fields[category]!: enabled,
        // Names the wording the client was shown when they agreed.
        if (category == PrivacySharingCategory.supportChat && enabled)
          _chatConsentField: supportChatConsentVersion,
      },
      options: _accountOptions,
    );
    return _decodePreferences(response.data);
  }

  void _ensureConfigured() {
    if (_apiClient.dio.options.baseUrl.trim().isEmpty) {
      throw StateError('The privacy preferences service is not configured.');
    }
  }

  PrivacyPreferences _decodePreferences(Object? body) {
    if (body case {'data': {'preferences': final Map preferences}}) {
      bool shared(PrivacySharingCategory category) =>
          preferences[_fields[category]] == true;
      final rawExcluded = preferences['meal_adherence_excluded_member_ids'];
      final excluded = rawExcluded is List
          ? [
              for (final id in rawExcluded)
                if (id is String && id.isNotEmpty) id,
            ]
          : const <String>[];

      return PrivacyPreferences(
        shareNutritionRecords: shared(PrivacySharingCategory.nutritionRecords),
        shareMealAdherence: shared(PrivacySharingCategory.mealAdherence),
        shareMealPhotos: shared(PrivacySharingCategory.mealPhotos),
        shareProgressPhotos: shared(PrivacySharingCategory.progressPhotos),
        shareActivityData: shared(PrivacySharingCategory.activityData),
        shareSupportChat: shared(PrivacySharingCategory.supportChat),
        supportChatConsentCurrent:
            shared(PrivacySharingCategory.supportChat) &&
            preferences[_chatConsentField] == supportChatConsentVersion,
        mealAdherenceExcludedMemberIds: List.unmodifiable(excluded),
      );
    }
    throw const FormatException('Invalid privacy preferences response.');
  }
}
