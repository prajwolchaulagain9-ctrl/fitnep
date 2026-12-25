import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:fitnep/repo/authentication/privacy_preferences_repository_impl.dart';
import 'package:fitnep/model/authentication/privacy_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Given privacy preferences, when they are read or saved, then only the active client account preferences are used", () async {
    final auth = _Auth()..user = _User('first');
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
    addTearDown(dio.close);
    final repository = PrivacyPreferencesRepositoryImpl(
      ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
      ),
      'first',
    );
    final requests = <RequestOptions>[];
    var enabled = false;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          expect(request.uri.path, '/privacy/preferences');
          expect(request.headers['Authorization'], 'Bearer token-first');
          if (request.method == 'PATCH') {
            expect(request.data, {'share_progress_photos': true});
            enabled = true;
          }
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'data': {
                  'preferences': {
                    'share_nutrition_records': true,
                    'share_progress_photos': enabled,
                  },
                },
              },
            ),
          );
        },
      ),
    );

    final initial = await repository.loadPreferences();
    expect(initial.shareNutritionRecords, isTrue);
    expect(initial.shareProgressPhotos, isFalse);
    expect(initial.shareActivityData, isFalse);
    final saved = await repository.setSharing(
      PrivacySharingCategory.progressPhotos,
      true,
    );
    expect(saved.shareNutritionRecords, isTrue);
    expect(saved.shareProgressPhotos, isTrue);
    expect(saved.shareMealPhotos, isFalse);
    expect((await repository.loadPreferences()).shareProgressPhotos, isTrue);

    auth.user = _User('second');
    await expectLater(
      repository.loadPreferences(),
      throwsA(isA<DioException>()),
    );
    await expectLater(
      repository.setSharing(PrivacySharingCategory.progressPhotos, false),
      throwsA(isA<DioException>()),
    );
    expect(requests.map((request) => request.method), ['GET', 'PATCH', 'GET']);
  });

  test("Given privacy preferences, when share_support_chat is read or saved, then it uses its own field (Phase C step 1)", () async {
    final auth = _Auth()..user = _User('client');
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
    addTearDown(dio.close);
    final repository = PrivacyPreferencesRepositoryImpl(
      ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
      ),
      'client',
    );
    final patches = <Object?>[];
    var stored = <String, Object?>{
      'share_nutrition_records': true,
      'share_meal_photos': true,
    };
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.method == 'PATCH') {
            patches.add(request.data);
            stored = {...stored, ...(request.data as Map<String, Object?>)};
          }
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'data': {'preferences': stored},
              },
            ),
          );
        },
      ),
    );

    // Absent from the response: off.
    final initial = await repository.loadPreferences();
    expect(initial.shareSupportChat, isFalse);
    expect(initial.isShared(PrivacySharingCategory.supportChat), isFalse);

    final on = await repository.setSharing(
      PrivacySharingCategory.supportChat,
      true,
    );
    final off = await repository.setSharing(
      PrivacySharingCategory.supportChat,
      false,
    );
    // Only this choice is sent, and turning it on names the wording agreed to.
    expect(patches, [
      {'share_support_chat': true, 'support_chat_consent_version': 2},
      {'share_support_chat': false},
    ]);
    expect(on.shareSupportChat, isTrue);
    expect(on.supportChatConsentCurrent, isTrue);
    expect(off.supportChatConsentCurrent, isFalse);
    expect(off.shareSupportChat, isFalse);
    // The other choices come back unchanged.
    for (final saved in [on, off]) {
      expect(saved.shareNutritionRecords, isTrue);
      expect(saved.shareMealPhotos, isTrue);
      expect(saved.shareProgressPhotos, isFalse);
      expect(saved.shareActivityData, isFalse);
    }

    // Only `true` counts as on.
    stored = {'share_support_chat': 'true'};
    expect((await repository.loadPreferences()).shareSupportChat, isFalse);

    // Sharing without the current wording asks the client to review it.
    for (final version in [null, 1, '2', 3]) {
      stored = {
        'share_support_chat': true,
        'support_chat_consent_version': version,
      };
      final earlier = await repository.loadPreferences();
      expect(earlier.shareSupportChat, isTrue);
      expect(earlier.supportChatNeedsReview, isTrue, reason: '$version');
    }
    stored = {'share_support_chat': false, 'support_chat_consent_version': 2};
    final withdrawn = await repository.loadPreferences();
    expect(withdrawn.supportChatConsentCurrent, isFalse);
    expect(withdrawn.supportChatNeedsReview, isFalse);
  });

  test('the app and the server use the same Support Chat consent version', () {
    final server = File('functions/src/privacy_preferences_repository.ts')
        .readAsStringSync();
    expect(
      server,
      contains(
        'export const supportChatConsentVersion = $supportChatConsentVersion;',
      ),
    );
  });

  test("Given default privacy preferences, when Support Chat consent is checked, then it is off by default and part of equality", () {
    expect(PrivacyPreferences.defaults.shareSupportChat, isFalse);
    expect(
      PrivacyPreferences.defaults.isShared(PrivacySharingCategory.supportChat),
      isFalse,
    );
    const on = PrivacyPreferences(shareSupportChat: true);
    expect(on.isShared(PrivacySharingCategory.supportChat), isTrue);
    for (final category in PrivacySharingCategory.values) {
      if (category != PrivacySharingCategory.supportChat) {
        expect(on.isShared(category), isFalse, reason: category.name);
      }
    }
    expect(on == PrivacyPreferences.defaults, isFalse);
    expect(on, const PrivacyPreferences(shareSupportChat: true));
    expect(
      on.hashCode,
      const PrivacyPreferences(shareSupportChat: true).hashCode,
    );
  });

  test("Given privacy preferences, when they are read, then meal adherence sharing and excluded care-team members are returned", () async {
    final auth = _Auth()..user = _User('client');
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
    addTearDown(dio.close);
    final repository = PrivacyPreferencesRepositoryImpl(
      ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
      ),
      'client',
    );
    final patches = <Object?>[];
    var stored = <String, Object?>{
      'share_meal_adherence': true,
      'meal_adherence_excluded_member_ids': ['staff-2', 'staff-7', 3, ''],
    };
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.method == 'PATCH') {
            patches.add(request.data);
            stored = {...stored, ...(request.data as Map<String, Object?>)};
          }
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'data': {'preferences': stored},
              },
            ),
          );
        },
      ),
    );

    final loaded = await repository.loadPreferences();
    expect(loaded.shareMealAdherence, isTrue);
    expect(loaded.isShared(PrivacySharingCategory.mealAdherence), isTrue);
    expect(loaded.mealAdherenceExcludedMemberIds, ['staff-2', 'staff-7']);
    expect(
      loaded,
      const PrivacyPreferences(
        shareMealAdherence: true,
        mealAdherenceExcludedMemberIds: ['staff-2', 'staff-7'],
      ),
    );
    expect(
      loaded ==
          const PrivacyPreferences(
            shareMealAdherence: true,
            mealAdherenceExcludedMemberIds: ['staff-2'],
          ),
      isFalse,
    );

    final off = await repository.setSharing(
      PrivacySharingCategory.mealAdherence,
      false,
    );
    expect(patches, [
      {'share_meal_adherence': false},
    ]);
    expect(off.shareMealAdherence, isFalse);
    expect(off.mealAdherenceExcludedMemberIds, ['staff-2', 'staff-7']);
  });
}

class _Auth extends Fake implements FirebaseAuth {
  User? user;

  @override
  User? get currentUser => user;
}

class _User extends Fake implements User {
  _User(this.uid);

  @override
  final String uid;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'token-$uid';
}
