import 'dart:async';
import 'dart:convert';

import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/repo/client/meal_photo_picker.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/view/client/pages/client_meals_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

const _day = (
  planId: 'plan-1',
  version: 2,
  date: '2026-12-10',
  meals: <ClientMeal>[
    (
      key: 'meal-0',
      reminderKey: null,
      name: 'Breakfast',
      time: null,
      foods: [],
    ),
    (key: 'meal-1', reminderKey: null, name: 'Lunch', time: null, foods: []),
  ],
  statuses: {
    'meal-0': ClientMealStatus.logged,
    'meal-1': ClientMealStatus.skipped,
  },
);

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('select and review a photo for one meal at 320 px ($mode)', (
      tester,
    ) async {
      final picker = _Picker()..file = XFile.fromData(_png);
      await _openMeals(tester, picker, mode);

      await _tap(tester, find.text('Add meal photo').last);
      expect(find.textContaining('Lunch ·'), findsOneWidget);
      final source = mode == ThemeMode.light
          ? ImageSource.camera
          : ImageSource.gallery;
      await _pick(
        tester,
        find.text(
          source == ImageSource.camera ? 'Take photo' : 'Choose from gallery',
        ),
      );
      expect(picker.source, source);
      expect(find.bySemanticsLabel('Selected meal photo'), findsOneWidget);
      expect(find.text('Could not preview this photo.'), findsNothing);
      await _tap(tester, find.byTooltip('Close meal photo'));

      expect(find.text('Review meal photo'), findsOneWidget);
      expect(find.text('Add meal photo'), findsOneWidget);
      await _tap(tester, find.text('Review meal photo'));

      picker.file = null;
      await _pick(tester, find.text('Choose from gallery'));
      expect(find.bySemanticsLabel('Selected meal photo'), findsOneWidget);
      await _tap(tester, find.text('Remove photo'));
      await _tap(tester, find.byTooltip('Close meal photo'));
      expect(find.text('Review meal photo'), findsNothing);
      expect(find.text('Add meal photo'), findsNWidgets(2));
      expect(find.text('Logged'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('permission errors and invalid files leave the picker usable', (
    tester,
  ) async {
    final picker = _Picker()
      ..error = PlatformException(code: 'camera_access_denied');
    await _openMeals(tester, picker, ThemeMode.dark);

    await _tap(tester, find.text('Add meal photo').first);
    await _pick(tester, find.text('Take photo'));
    expect(find.textContaining('Allow camera access'), findsOneWidget);
    expect(find.text('Upload photo'), findsNothing);

    picker.error = null;
    picker.file = XFile.fromData(Uint8List(maxMealPhotoBytes + 1));
    await _pick(tester, find.text('Choose from gallery'));
    expect(find.text(mealPhotoFileMessage), findsOneWidget);
    expect(find.text('Upload photo'), findsNothing);

    picker.file = XFile.fromData(Uint8List.fromList([0xff, 0xd8, 0xff]));
    await _pick(tester, find.text('Choose from gallery'));
    expect(
      find.text('Could not read this image. Choose another photo.'),
      findsOneWidget,
    );
    expect(find.text('Upload photo'), findsNothing);

    picker.file = XFile.fromData(_png);
    await _pick(tester, find.text('Choose from gallery'));
    expect(find.text(mealPhotoFileMessage), findsNothing);
    expect(find.text('Upload photo'), findsOneWidget);
  });

  testWidgets('queues a timed-out upload and retries it with the original ID', (
    tester,
  ) async {
    final picker = _Picker()..file = XFile.fromData(_png);
    final repository = _Uploads();
    await _openMeals(tester, picker, ThemeMode.dark, repository: repository);

    await _tap(tester, find.text('Add meal photo').last);
    await _pick(tester, find.text('Choose from gallery'));
    expect(repository.requests, isEmpty);

    final upload = find.widgetWithText(FilledButton, 'Upload photo');
    await tester.ensureVisible(upload);
    await tester.tap(upload);
    await tester.pump();
    final (clientId, draft, request) = repository.requests.single;
    expect(clientId, 'client-1');
    expect(draft.meal, (
      planId: _day.planId,
      planVersion: _day.version,
      scheduledDate: _day.date,
      mealKey: 'meal-1',
    ));
    expect(draft.bytes, _png);
    final pending = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Uploading photo…'),
    );
    expect(pending.onPressed, isNull);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton && widget.tooltip == 'Close meal photo',
            ),
          )
          .onPressed,
      isNull,
    );

    request.completeError(
      const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'The request timed out.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Queued on this device'), findsOneWidget);
    expect(find.bySemanticsLabel('Selected meal photo'), findsNothing);
    expect(find.text('Photo uploaded'), findsNothing);

    final retry = find.text('Retry queued photo');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(repository.requests, hasLength(2));
    final retried = repository.requests.last.$2;
    expect(retried.id, draft.id);
    expect(retried.meal, draft.meal);
    expect(retried.bytes, draft.bytes);
    repository.completeUpload();
    await tester.pumpAndSettle();

    expect(find.text('Meal photo uploaded'), findsOneWidget);
    expect(find.text('Queued on this device'), findsNothing);
    expect(find.text('Review meal photo'), findsNothing);
    expect(find.text('Skipped'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opens privacy preferences when sharing is required and keeps the photo',
    (tester) async {
      final picker = _Picker()..file = XFile.fromData(_png);
      final repository = _Uploads();
      await _openMeals(tester, picker, ThemeMode.light, repository: repository);

      await _tap(tester, find.text('Add meal photo').first);
      await _pick(tester, find.text('Take photo'));
      final upload = find.text('Upload photo');
      await tester.ensureVisible(upload);
      await tester.tap(upload);
      await tester.pump();
      repository.requests.single.$3.completeError(
        const MealPhotoFailure(
          MealPhotoFailureKind.sharingRequired,
          'Enable Share meal photos in Privacy preferences to upload a meal photo.',
        ),
      );
      await tester.pumpAndSettle();

      await _tap(tester, find.text('Privacy preferences'));
      expect(find.text('Share meal photos'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back'));
      expect(find.bySemanticsLabel('Selected meal photo'), findsOneWidget);
      expect(find.text('Retry upload'), findsOneWidget);
      expect(repository.requests, hasLength(1));

      await _tap(tester, find.byTooltip('Close meal photo'));
      final queuedRetry = find.text('Retry queued photo');
      await tester.ensureVisible(queuedRetry);
      await tester.tap(queuedRetry);
      await tester.pump();
      expect(repository.requests.last.$2.id, repository.requests.first.$2.id);
      expect(repository.requests, hasLength(2));
      repository.completeUpload();
      await tester.pumpAndSettle();
      expect(find.text('Meal photo uploaded'), findsOneWidget);
      expect(find.text('Review meal photo'), findsNothing);
    },
  );
}

Future<void> _openMeals(
  WidgetTester tester,
  _Picker picker,
  ThemeMode mode, {
  _Uploads? repository,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 660);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const ClientMealsPage(clientId: 'client-1'),
      ),
      GoRoute(
        path: AppRoutes.clientPrivacyPreferences,
        builder: (_, _) =>
            Scaffold(appBar: AppBar(title: const Text('Share meal photos'))),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mealPhotoPickerProvider.overrideWithValue(_DecodedPicker(picker)),
        mealPhotoRepositoryProvider.overrideWithValue(repository ?? _Uploads()),
        clientDailyMealsProvider.overrideWith(
          (ref, clientId) async => (
            day: _day,
            date: _day.date,
            today: _day.date,
            period: (start: _day.date, end: _day.date),
            planDay: 1,
            startUnavailable: false,
            planNotStarted: false,
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Uploads extends Fake implements MealPhotoRepository {
  final requests = <(String, MealPhotoUpload, Completer<MealPhoto>)>[];

  @override
  Future<MealPhoto> upload(String clientId, MealPhotoUpload upload) {
    final request = Completer<MealPhoto>();
    requests.add((clientId, upload, request));
    return request.future;
  }

  void completeUpload() {
    final (_, draft, request) = requests.last;
    request.complete(
      MealPhoto.fromJson({
        'id': 'photo-1',
        'recorded_at': '2026-12-10T06:15:00Z',
        'details': {
          'content_type': draft.format.contentType,
          ...draft.meal.toJson(),
        },
      }),
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  final container = ProviderScope.containerOf(
    tester.element(find.byType(ClientMealsPage)),
  );
  final picker = container.read(mealPhotoPickerProvider) as _DecodedPicker;
  await tester.runAsync(() async {
    await tester.tap(finder);
    await picker.pending!.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
  });
  await tester.pumpAndSettle();
}

class _DecodedPicker extends MealPhotoPicker {
  _DecodedPicker(super.picker);

  Future<MealPhotoUpload?>? pending;

  @override
  Future<MealPhotoUpload?> pick(
    ScheduledMealIdentity meal,
    ImageSource source,
  ) => pending = super.pick(meal, source);
}

class _Picker extends Fake implements ImagePicker {
  XFile? file;
  PlatformException? error;
  ImageSource? source;

  @override
  bool supportsImageSource(ImageSource source) => true;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    this.source = source;
    expect(requestFullMetadata, isFalse);
    if (error case final failure?) throw failure;
    return file;
  }
}
