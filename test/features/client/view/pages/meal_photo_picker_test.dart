import 'dart:convert';

import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/repo/client/meal_photo_picker.dart';
import 'package:fitnep/view/client/pages/client_meals_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

const _day = (
  planId: 'plan-1',
  version: 2,
  date: '2026-12-10',
  meals: <ClientMeal>[
    (key: 'meal-0', name: 'Breakfast', time: null, foods: []),
    (key: 'meal-1', name: 'Lunch', time: null, foods: []),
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
      await _tap(
        tester,
        find.text(
          source == ImageSource.camera ? 'Take photo' : 'Choose from gallery',
        ),
      );
      expect(picker.source, source);
      expect(find.bySemanticsLabel('Selected meal photo'), findsOneWidget);
      expect(find.text('Could not preview this photo.'), findsNothing);
      await _tap(tester, find.text('Use photo'));

      expect(find.text('Review meal photo'), findsOneWidget);
      expect(find.text('Add meal photo'), findsOneWidget);
      await _tap(tester, find.text('Review meal photo'));

      picker.file = null;
      await _tap(tester, find.text('Choose from gallery'));
      expect(find.bySemanticsLabel('Selected meal photo'), findsOneWidget);
      await _tap(tester, find.text('Remove photo'));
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
    await _tap(tester, find.text('Take photo'));
    expect(find.textContaining('Allow camera access'), findsOneWidget);
    expect(find.text('Use photo'), findsNothing);

    picker.error = null;
    picker.file = XFile.fromData(Uint8List(maxMealPhotoBytes + 1));
    await _tap(tester, find.text('Choose from gallery'));
    expect(find.text(mealPhotoFileMessage), findsOneWidget);
    expect(find.text('Use photo'), findsNothing);

    picker.file = XFile.fromData(_png);
    await _tap(tester, find.text('Choose from gallery'));
    expect(find.text(mealPhotoFileMessage), findsNothing);
    expect(find.text('Use photo'), findsOneWidget);
  });
}

Future<void> _openMeals(
  WidgetTester tester,
  _Picker picker,
  ThemeMode mode,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 660);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mealPhotoPickerProvider.overrideWithValue(MealPhotoPicker(picker)),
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
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const ClientMealsPage(clientId: 'client-1'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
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
