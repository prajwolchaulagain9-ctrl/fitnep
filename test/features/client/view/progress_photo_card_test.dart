import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fitnep/model/authentication/privacy_preferences.dart';
import 'package:fitnep/model/client/client_photo.dart';
import 'package:fitnep/repo/authentication/privacy_preferences_repository.dart';
import 'package:fitnep/repo/client/client_photo_picker.dart';
import 'package:fitnep/repo/client/progress_photo_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/view/client/widgets/progress_photo_card.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

final _photo = (
  bytes: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
  ),
  format: ClientPhotoFormat.png,
);

void main() {
  for (final (mode, label, source) in [
    (ThemeMode.light, 'Take photo', ImageSource.camera),
    (ThemeMode.dark, 'Choose from gallery', ImageSource.gallery),
  ]) {
    testWidgets(
      "Given $source in $mode mode, when the photo card previews it, then it previews before uploading",
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 600);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final picker = _Picker();
        final requests = <RequestOptions>[];
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                requests.add(options);
                if (mode == ThemeMode.dark && requests.length == 1) {
                  handler.reject(
                    DioException(
                      requestOptions: options,
                      type: DioExceptionType.receiveTimeout,
                    ),
                  );
                  return;
                }
                handler.resolve(
                  Response<Object?>(
                    requestOptions: options,
                    statusCode: 201,
                    data: {
                      'data': {
                        'record': {'id': 'progress-1'},
                      },
                    },
                  ),
                );
              },
            ),
          );
        addTearDown(dio.close);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              clientPhotoPickerProvider.overrideWithValue(picker),
              privacyPreferencesRepositoryProvider.overrideWithValue(
                _PrivacyPreferences(sharing: true),
              ),
              progressPhotoRepositoryProvider.overrideWithValue(
                ProgressPhotoRepository(dio),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              home: const Scaffold(
                body: ProgressPhotoCard(clientId: 'client-1'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Add progress photo'));
        await tester.pumpAndSettle();
        expect(find.text('Upload photo'), findsNothing);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(picker.source, source);
        expect(find.byType(Image), findsOneWidget);
        expect(requests, isEmpty);

        final upload = find.text('Upload photo');
        await tester.ensureVisible(upload);
        await tester.tap(upload);
        await tester.pumpAndSettle();

        if (mode == ThemeMode.dark) {
          expect(find.byType(Image), findsOneWidget);
          expect(find.textContaining('took too long'), findsOneWidget);
          await tester.ensureVisible(upload);
          await tester.tap(upload);
          await tester.pumpAndSettle();
          expect(requests, hasLength(2));
          expect(
            requests.last.headers['X-FitNep-Upload-Id'],
            requests.first.headers['X-FitNep-Upload-Id'],
          );
        }
        final request = requests.last;
        expect(
          request.headers['X-FitNep-Upload-Id'],
          matches(r'^[a-f0-9]{32}$'),
        );
        expect(request.method, 'POST');
        expect(request.path, 'clients/client-1/records/progress-photos');
        expect(request.contentType, 'image/png');
        expect(request.data, _photo.bytes);
        expect(request.extra[ApiClient.expectedAccountUid], 'client-1');
        expect(find.text('Progress photo uploaded.'), findsOneWidget);
      },
    );
  }

  testWidgets(
    "Given the photo card, when it uploads, then it requires the existing progress photo sharing preference",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyPreferencesRepositoryProvider.overrideWithValue(
              _PrivacyPreferences(sharing: false),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ProgressPhotoCard(clientId: 'client-1')),
          ),
        ),
      );
      await tester.tap(find.text('Add progress photo'));
      await tester.pumpAndSettle();
      expect(find.text('Privacy preferences'), findsOneWidget);
      expect(find.text('Take photo'), findsNothing);
      expect(find.text('Choose from gallery'), findsNothing);
      expect(find.text('Upload photo'), findsNothing);
    },
  );
}

class _Picker extends Fake implements ClientPhotoPicker {
  ImageSource? source;

  @override
  bool get supportsCamera => true;

  @override
  Future<ClientPhoto?> pick(ImageSource source) async {
    this.source = source;
    return _photo;
  }
}

class _PrivacyPreferences extends Fake implements PrivacyPreferencesRepository {
  _PrivacyPreferences({required this.sharing});

  final bool sharing;

  @override
  Future<PrivacyPreferences> loadPreferences() async =>
      PrivacyPreferences(shareProgressPhotos: sharing);
}
