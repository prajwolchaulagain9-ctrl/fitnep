import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/view/health_assessment/pages/intake_editor_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('lib/view/assets/fonts/Inter-Variable.ttf'));
    await font.load();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    "Given an intake birthday, when the editor shows and verifies it, then the birthday rolls in both calendars and guardian consent is verified",
    (tester) async {
      final api = _IntakeApi()..profileReady = false;
      await _open(tester, api, theme: AppTheme.dark);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('contact_phone')),
        '+977 9800000000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('contact_email')),
        'client@example.test',
      );
      await tester.enterText(
        find.byKey(const ValueKey('current_country')),
        'Nepal',
      );
      await tester.enterText(
        find.byKey(const ValueKey('emergency_contact_phone')),
        '+977 9800000001',
      );
      await tester.enterText(
        find.byKey(const ValueKey('package_choice')),
        'basic',
      );
      await _tap(tester, 'Male');
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await _tap(tester, 'Next');
      expect(find.text('Confirm your date of birth'), findsOneWidget);
      expect(api.lastDraft, isNull);
      await _tap(tester, 'Cancel');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');
      final initialBirthDate = DateTime.utc(
        DateTime.now().toUtc().year - 16,
        7,
        10,
      );
      final dateField = find.widgetWithText(TextFormField, 'Date of birth *');
      await tester.enterText(
        dateField,
        initialBirthDate.toIso8601String().substring(0, 10),
      );
      await tester.tap(find.byTooltip('Choose date from calendar'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await _tap(tester, 'Nepali (B.S.)');
      final dayWheel = tester.widget<CupertinoPicker>(
        find.byKey(const ValueKey('Nepali day')),
      );
      final controller = dayWheel.scrollController!;
      final direction = controller.selectedItem == 0 ? 1 : -1;
      controller.jumpToItem(controller.selectedItem + direction);
      await tester.pumpAndSettle();
      final selectedDate = initialBirthDate
          .add(Duration(days: direction))
          .toIso8601String()
          .substring(0, 10);
      await _tap(tester, 'English (A.D.)');
      expect(find.textContaining('$selectedDate A.D.'), findsOneWidget);
      await _tap(tester, 'Use date');
      expect(
        tester.widget<TextFormField>(dateField).controller!.text,
        selectedDate,
      );
      expect(api.profileUpdate, isNull);
      await _tap(tester, 'Save and continue');
      expect(find.text('Parent or guardian consent'), findsOneWidget);
      expect(api.lastDraft, isNull);
      await _tap(tester, 'Confirm permission');
      expect(find.text('Step 2 of 4'), findsOneWidget);
      expect(api.profileUpdate, {
        'expected_client_id': 'client-1',
        'date_of_birth': selectedDate,
        'guardian_consent_confirmed': true,
      });
      expect(api.lastDraft?['answers'], {
        'full_name': 'Saved Name',
        'contact_phone': '+977 9800000000',
        'contact_email': 'client@example.test',
        'gender': 'Male',
        'current_country': 'Nepal',
        'emergency_contact_phone': '+977 9800000001',
        'package_choice': 'basic',
        'height_cm': '175',
        'weight_kg': '70',
      });
    },
  );

  testWidgets(
    "Given a partial draft with allergies blank, when the user submits, then it cannot be submitted",
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api);
      // The draft already answers "None", which collapses the free-text field
      // behind the chip, so clearing the chip is what makes the answer blank.
      await _advanceTo(tester, find.text('No allergies'));
      await _tap(tester, 'No allergies');
      final allergies = find.byKey(const ValueKey('allergies'));
      await tester.ensureVisible(allergies);
      await tester.enterText(allergies, '');
      await tester.pumpAndSettle();

      await _tap(tester, 'Submit updated intake');
      expect(find.text('Food allergies is required.'), findsOneWidget);
      expect(api.submissions, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(api.lastDraft?['answers'], isNot(contains('allergies')));
    },
  );

  testWidgets(
    "Given a due BMI check-in, when the user confirms unchanged measurements, then the check-in is confirmed",
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api, bmiCheckIn: true);
      expect(find.text('BMI check-in'), findsOneWidget);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      await _advanceTo(tester, find.text('Save check-in'));
      expect(api.lastDraft, isNull);
      await _tap(tester, 'Save check-in');
      expect(api.submissions.single['expected_version'], 1);
      expect(api.submissions.single['answers']['height_cm'], '175');
      expect(api.submissions.single['answers']['weight_kg'], '70');
    },
  );

  testWidgets(
    "Given feet and inches, when an intake draft is saved and submitted, then they survive the draft and submit as cm",
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api, theme: AppTheme.dark, textScale: 1.6);
      await _tap(tester, 'ft and in');
      final feet = find.byKey(const ValueKey('height_feet'));
      final inches = find.byKey(const ValueKey('height_inches'));
      await tester.ensureVisible(feet);
      expect(tester.widget<TextFormField>(feet).controller!.text, '5');
      expect(
        tester.getTopLeft(inches).dy,
        greaterThan(tester.getTopLeft(feet).dy),
      );
      await tester.ensureVisible(inches);
      await tester.enterText(inches, '12');
      await _tap(tester, 'Next');
      expect(find.text('Use whole feet and inches under 12.'), findsOneWidget);
      expect(api.lastDraft, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api, theme: AppTheme.dark, textScale: 1.6);
      expect(tester.widget<TextFormField>(inches).controller!.text, '12');
      await tester.ensureVisible(inches);
      await tester.enterText(inches, '7');
      await tester.pumpAndSettle();
      expect(find.text('24.2 kg/m²'), findsOneWidget);
      await _tap(tester, 'cm');
      expect(find.text('170.18'), findsOneWidget);
      await _tap(tester, 'ft and in');
      expect(tester.widget<TextFormField>(inches).controller!.text, '7');

      await _advanceTo(tester, find.text('Submit updated intake'));
      await _tap(tester, 'Submit updated intake');
      expect(api.submissions.single['answers']['height_cm'], '170.18');
      expect(api.submissions.single['answers'], isNot(contains('height_feet')));
      expect(
        api.submissions.single['answers'],
        isNot(contains('height_inches')),
      );
    },
  );

  testWidgets(
    "Given the dietary restrictions field, when it shows, then it is required and can be answered with None",
    (tester) async {
      // A saved draft from before the question was shown has no answer.
      final api = _IntakeApi()
        ..prepareRequestedRevision()
        .._draftRevision = 1;
      api._answers.remove('dietary_restrictions');
      await _open(tester, api);
      await _advanceTo(tester, find.text('No restrictions'));
      final restrictions = find.byKey(const ValueKey('dietary_restrictions'));
      expect(restrictions, findsOneWidget);
      expect(
        find.widgetWithText(TextFormField, 'Dietary restrictions *'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'No restrictions'),
            )
            .selected,
        isFalse,
      );

      await _tap(tester, 'Submit updated intake');
      expect(find.text('Dietary restrictions is required.'), findsOneWidget);
      expect(api.submissions, isEmpty);

      await _tap(tester, 'No restrictions');
      expect(restrictions, findsNothing);
      await _tap(tester, 'Submit updated intake');
      expect(api.submissions, isNotEmpty);
      expect(api.submissions.first['answers']['dietary_restrictions'], 'None');
    },
  );

  testWidgets(
    "Given a saved draft, when it reopens, then it shows its dietary restrictions answer",
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      api._answers['dietary_restrictions'] = 'Gluten-free';
      await _open(tester, api);
      await _advanceTo(tester, find.text('No restrictions'));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dietary_restrictions')),
          matching: find.text('Gluten-free'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'No restrictions'),
            )
            .selected,
        isFalse,
      );

      // A saved "None" answer shows as the selected chip.
      await tester.pumpWidget(const SizedBox.shrink());
      api._answers['dietary_restrictions'] = 'None';
      await _open(tester, api);
      await _advanceTo(tester, find.text('No restrictions'));
      expect(find.byKey(const ValueKey('dietary_restrictions')), findsNothing);
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'No restrictions'),
            )
            .selected,
        isTrue,
      );
    },
  );

  testWidgets(
    "Given a lost resubmission response, when the user retries, then it resubmits with the same request ID",
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api);
      expect(find.text('Pending information'), findsOneWidget);
      expect(find.text('Update your goals.'), findsOneWidget);
      await _tap(tester, 'Next');
      final goals = find.byKey(const ValueKey('fitness_goals'));
      await tester.ensureVisible(goals);
      await tester.enterText(goals, 'Improve endurance');
      await tester.pumpAndSettle();
      await _tap(tester, 'Next');

      await _advanceTo(tester, find.text('Submit updated intake'));
      await _tap(tester, 'Submit updated intake');
      expect(find.text('Health intake'), findsOneWidget);
      await _tap(tester, 'Submit updated intake');
      expect(api.submissions, hasLength(2));
      expect(api.submissions.first, api.submissions.last);
      expect(api.submissions.last['expected_version'], 1);
      expect(api.submissions.last['answers']['waist_cm'], '78');
      expect(
        api.submissions.last['request_id'],
        matches(RegExp(r'^[a-f0-9]{32}$')),
      );
      expect(find.text('Health intake submitted.'), findsOneWidget);
      expect(find.text('Client dashboard'), findsOneWidget);

      final reviewSharing = find.text('Review sharing');
      await tester.pump(const Duration(seconds: 4));
      expect(reviewSharing, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Health intake submitted.'), findsNothing);
      expect(reviewSharing, findsNothing);
    },
  );

  testWidgets(
    "Given an unpaid client, when they complete steps and resume a saved draft, then they can do both",
    (tester) async {
      final api = _IntakeApi()..membershipActive = false;
      await _open(tester, api);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('full_name')), findsOneWidget);
      expect(find.byKey(const ValueKey('waist_cm')), findsNothing);
      expect(find.byKey(const ValueKey('hip_cm')), findsNothing);
      expect(find.byKey(const ValueKey('chest_cm')), findsNothing);
      expect(find.byIcon(Icons.height_rounded), findsOneWidget);
      expect(find.byIcon(Icons.monitor_weight_outlined), findsOneWidget);
      expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
      expect(
        find.text('Enter your height and weight to see your estimate.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('contact_phone')),
        '+977 9800000000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('contact_email')),
        'client@example.test',
      );
      await tester.enterText(
        find.byKey(const ValueKey('current_country')),
        'Nepal',
      );
      await tester.enterText(
        find.byKey(const ValueKey('emergency_contact_phone')),
        '+977 9800000001',
      );
      await tester.enterText(
        find.byKey(const ValueKey('package_choice')),
        'basic',
      );
      await _tap(tester, 'Male');
      await _tap(tester, 'Next');
      expect(find.text('Height (cm) is required.'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await tester.pump();
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');
      expect(find.text('Step 2 of 4'), findsOneWidget);
      expect(api.lastDraft?['answers'], {
        'full_name': 'Saved Name',
        'contact_phone': '+977 9800000000',
        'contact_email': 'client@example.test',
        'gender': 'Male',
        'current_country': 'Nepal',
        'emergency_contact_phone': '+977 9800000001',
        'package_choice': 'basic',
        'height_cm': '175',
        'weight_kg': '70',
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api);
      expect(find.text('Step 2 of 4'), findsOneWidget);
      await _tap(tester, 'Back');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
    },
  );

  testWidgets(
    "Given an intake in progress, when the user goes back and reopens it, then the exact step and unfinished answers are restored",
    (tester) async {
      final api = _IntakeApi();
      await _open(tester, api, fromDashboard: true);
      await _tap(tester, 'Open intake');
      expect(find.text('* Required fields'), findsOneWidget);
      expect(
        find.widgetWithText(TextFormField, 'Height (cm) *'),
        findsOneWidget,
      );
      final email = find.byKey(const ValueKey('contact_email'));
      expect(
        find.widgetWithText(TextFormField, 'Alternate email'),
        findsOneWidget,
      );
      expect(tester.widget<TextFormField>(email).controller!.text, isEmpty);
      expect(
        find.widgetWithText(TextFormField, 'Emergency contact phone number'),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await _tap(tester, 'Next');
      expect(find.text('Medical history *'), findsOneWidget);
      expect(find.text('Medications *'), findsOneWidget);
      await _tap(tester, 'No medical history');
      await _tap(tester, 'Next');
      expect(find.text('Medications is required.'), findsOneWidget);
      await _tap(tester, 'No medications or supplements');
      await _tap(tester, 'Next');
      expect(find.text('Step 3 of 4'), findsOneWidget);
      expect(find.text('Diabetes *'), findsOneWidget);
      await _tap(tester, 'Next');
      expect(find.text('Diabetes is required.'), findsOneWidget);
      await _tap(tester, 'No');

      final water = find.byKey(const ValueKey('daily_water_intake'));
      await tester.enterText(water, '2.');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Open intake'), findsOneWidget);
      await _tap(tester, 'Open intake');
      expect(find.text('Step 3 of 4'), findsOneWidget);
      expect(tester.widget<TextFormField>(water).controller!.text, '2.');
      expect(find.text('Save draft'), findsNothing);

      await tester.enterText(water, '');
      await _tap(tester, 'Next');
      expect(find.text('Step 4 of 4'), findsOneWidget);
      expect(find.text('Food allergies *'), findsOneWidget);
      expect(find.text('Dietary restrictions *'), findsOneWidget);
      await _tap(tester, 'No allergies');
      await _tap(tester, 'No restrictions');
      await _tap(tester, 'Submit intake');
      expect(api.submissions.single['answers'], {
        'full_name': 'Saved Name',
        'height_cm': '175',
        'weight_kg': '70',
        'medical_history': 'None',
        'medications': 'None',
        'diabetes': 'No',
        'allergies': 'None',
        'dietary_restrictions': 'None',
      });
      await _tap(tester, 'Submit intake');
      expect(find.text('Client dashboard'), findsOneWidget);
    },
  );

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      "Given the compact intake in ${theme.brightness.name} mode, when it opens, then it is readable",
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final api = _IntakeApi();
        await _open(tester, api, theme: theme, textScale: 2);

        void expectReadableLabel(String label) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(label),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
        }

        final email = find.byKey(const ValueKey('contact_email'));
        final decoration = tester
            .widget<InputDecorator>(
              find.descendant(of: email, matching: find.byType(InputDecorator)),
            )
            .decoration;
        expect(decoration.fillColor, theme.inputDecorationTheme.fillColor);
        expectReadableLabel('Alternate email');
        expectReadableLabel('Height (cm) *');
        expectReadableLabel('Weight (kg) *');
        await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
        await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
        await _tap(tester, 'Next');

        expectReadableLabel('Medical history *');
        expectReadableLabel('Medications *');
        await _tap(tester, 'No medical history');
        await _tap(tester, 'No medications or supplements');
        await _tap(tester, 'Next');

        expectReadableLabel('Diabetes *');
        await _tap(tester, 'No');
        await _tap(tester, 'Next');
        expectReadableLabel('Food allergies *');
        expectReadableLabel('Dietary restrictions *');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given an edit made during cloud autosave, when the intake reopens, then the edit is kept",
    (tester) async {
      final api = _IntakeApi()
        .._draftRevision = 0
        .._answers['height_cm'] = '175'
        .._answers['weight_kg'] = '70';
      await _open(tester, api, fromDashboard: true);
      await _tap(tester, 'Open intake');
      final weight = find.byKey(const ValueKey('weight_kg'));
      api.draftGate = Completer<void>();
      await tester.enterText(weight, '72');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(api.lastDraft?['answers']['weight_kg'], '72');

      await tester.enterText(weight, '70');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open intake'));
      await tester.pump();
      api.draftGate!.complete();
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(weight).controller!.text, '70');
      expect(
        find.text('The saved intake changed while you were editing.'),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(api.lastDraft?['answers']['weight_kg'], '70');
    },
  );

  testWidgets(
    "Given an untouched intake, when onboarding values are checked, then prefills apply only to an untouched intake",
    (tester) async {
      final api = _IntakeApi()
        .._draftRevision = 0
        ..onboarding = {'status': 'completed', 'heightCm': 175, 'weightKg': 70};
      await _open(tester, api);
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '75');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api);
      expect(find.text('75'), findsOneWidget);
      expect(find.text('24.5 kg/m²'), findsOneWidget);
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _IntakeApi api, {
  bool fromDashboard = false,
  bool bmiCheckIn = false,
  ThemeData? theme,
  double textScale = 1,
}) async {
  final intake = IntakeEditorPage(clientId: 'client-1', bmiCheckIn: bmiCheckIn);
  final router = GoRouter(
    initialLocation: fromDashboard
        ? AppRoutes.clientHome
        : AppRoutes.intakeEditor,
    routes: [
      GoRoute(
        path: AppRoutes.clientHome,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Client dashboard')),
          body: TextButton(
            onPressed: () => context.push(AppRoutes.intakeEditor),
            child: const Text('Open intake'),
          ),
        ),
      ),
      GoRoute(path: AppRoutes.intakeEditor, builder: (_, _) => intake),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        intakeWorkspaceRepositoryProvider.overrideWithValue(api.repository),
        authorizationRepositoryProvider.overrideWithValue(_ProfileApi(api)),
      ],
      child: MaterialApp.router(
        theme: theme,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

/// Walks forward through the intake steps until [target] is on screen.
Future<void> _advanceTo(WidgetTester tester, Finder target) async {
  for (var step = 0; step < 6 && target.evaluate().isEmpty; step++) {
    await _tap(tester, 'Next');
  }
  expect(target, findsWidgets);
}

class _ProfileApi extends Fake implements AuthorizationRepository {
  _ProfileApi(this.api);

  final _IntakeApi api;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path == 'clients/client-1/bmi-check-in-schedule') {
      final today = nepalWallClock(DateTime.now())
          .toIso8601String()
          .substring(0, 10);
      return {
        'schedule': {'every_days': 15, 'first_due_date': today},
        'current_check_in': null,
      };
    }
    expect(path, 'profile/me');
    if (method == 'PATCH') {
      api.profileUpdate = data;
      api.profileReady = true;
    }
    return {
      'account': {'id': 'client-1'},
      'onboarding': ?api.onboarding,
    };
  }
}

class _IntakeApi {
  _IntakeApi() {
    _dio.interceptors.add(InterceptorsWrapper(onRequest: _handle));
  }

  final _dio = Dio(BaseOptions(baseUrl: 'https://example.test/'));
  IntakeWorkspaceRepository get repository => IntakeWorkspaceRepository(_dio);
  Map<String, dynamic> _answers = {'full_name': 'Saved Name'};
  Map<String, dynamic>? lastDraft;
  Completer<void>? draftGate;
  Map<String, dynamic>? profileUpdate;
  Map<String, dynamic>? onboarding;
  final submissions = <Map<String, dynamic>>[];
  var membershipActive = true;
  var profileReady = true;
  var _version = 0;
  var _draftRevision = 1;
  var _pending = false;

  void prepareRequestedRevision() {
    _version = 1;
    _draftRevision = 0;
    _pending = true;
    _answers = {
      'full_name': 'Saved Name',
      'age': '25',
      'date_of_birth': '2000-01-01',
      'contact_email': 'client@example.test',
      'contact_phone': '+977 9800000000',
      'gender': 'Male',
      'current_country': 'Nepal',
      'emergency_contact_phone': '+977 9800000001',
      'package_choice': 'basic',
      'height_cm': '175',
      'weight_kg': '70',
      'waist_cm': '78',
      'fitness_goals': 'Stay active',
      'medical_history': 'None',
      'medications': 'None',
      'diabetes': 'No',
      'allergies': 'None',
      'dietary_restrictions': 'None',
      'food_preferences': 'Rice',
      'dietary_preference': 'Vegetarian',
      'meal_types': 'Breakfast, Lunch',
      'daily_cooking_time': '2',
      'can_cook_daily': 'Yes',
      'meal_complexity': 'Simple',
      'repeat_meals': 'Yes',
      'cook_lunch_dinner_separately': 'No',
      'disliked_foods': 'None',
      'two_day_food_intake_log': 'Sample routine',
      'daily_energy_levels': 'Medium',
      'daily_water_intake': '2',
      'average_nightly_sleep_hours': '7',
      'daily_activity_level': 'High',
      'workout_frequency': '3',
    };
  }

  Future<void> _handle(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.method == 'PUT') {
      lastDraft = Map<String, dynamic>.from(options.data as Map);
      await draftGate?.future;
      _answers = Map<String, dynamic>.from(lastDraft!['answers'] as Map);
      _draftRevision++;
    } else if (options.method == 'POST') {
      final request = Map<String, dynamic>.from(options.data as Map);
      submissions.add(request);
      if (submissions.length == 1) {
        _version++;
        _draftRevision = 0;
        _pending = false;
        _answers = Map<String, dynamic>.from(request['answers'] as Map);
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          ),
        );
        return;
      }
    }
    handler.resolve(
      Response(
        requestOptions: options,
        statusCode: 200,
        data: {
          'data': {
            'client_id': 'client-1',
            'answers': _answers,
            'membership_active': membershipActive,
            'profile_ready': profileReady,
            'version': _version,
            'draft_revision': _draftRevision,
            'latest': _version == 0
                ? null
                : {
                    'client_id': 'client-1',
                    'version': _version,
                    'status': _pending ? 'information_requested' : 'submitted',
                    'review_note': _pending ? 'Update your goals.' : null,
                    'allergies': [],
                    'medical_conditions': [],
                    'sections': [],
                  },
          },
        },
      ),
    );
  }
}
