import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/view/onboarding/widgets/dietitian_photo.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, DietitianProfile dietitian) =>
      tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Center(
            child: DietitianPhotoView(dietitian: dietitian, size: 96),
          ),
        ),
      );

  for (final dietitian in fitnepDietitians) {
    testWidgets(
      'Given the photo of ${dietitian.name}, when it is shown, then the bundled picture loads without the initials',
      (tester) async {
        await show(tester, dietitian);
        Object? failure;
        await tester.runAsync(
          () => precacheImage(
            AssetImage(dietitian.photo.asset),
            tester.element(find.byType(DietitianPhotoView)),
            onError: (error, _) => failure = error,
          ),
        );
        await tester.pump();

        expect(failure, isNull);
        final drawn = tester.widget<RawImage>(find.byType(RawImage));
        expect(drawn.image, isNotNull);
        expect(drawn.fit, BoxFit.cover);
        expect(find.text(dietitian.initials), findsNothing);
        expect(
          tester.getSize(find.byType(DietitianPhotoView)),
          const Size.square(96),
        );
        expect(
          find.bySemanticsLabel('Photo of ${dietitian.name}'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'Given a photo that cannot be loaded, when it is shown, then the initials take its place',
    (tester) async {
      final known = fitnepDietitians.first;
      await tester.runAsync(() async {
        await show(
          tester,
          DietitianProfile(
            id: known.id,
            name: known.name,
            designation: known.designation,
            photo: const DietitianPhoto(
              asset: 'assets/images/dietitians/missing.jpg',
              zoom: 2,
              focusX: 0,
              focusY: 0,
            ),
            introduction: '',
            biography: '',
            expertise: const [],
            qualifications: const [],
            experience: const [],
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.text('PO'), findsOneWidget);
    },
  );
}
