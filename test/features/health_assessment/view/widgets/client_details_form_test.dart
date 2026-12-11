import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/view/health_assessment/widgets/client_details_form.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('profile saves age and guardian consent with health details', (
    tester,
  ) async {
    final api = _IntakeApi()..profileReady = false;
    await _open(tester, api);
    final date = find.widgetWithText(TextFormField, 'Date of birth');
    final year = DateTime.now().toUtc().year - 17;
    await tester.enterText(date, '$year-01-01');
    await tester.pumpAndSettle();
    expect(find.text('Parent or guardian consent'), findsOneWidget);
    await _tap(tester, 'Confirm permission');
    await tester.ensureVisible(find.byKey(const ValueKey('height_cm')));
    await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
    await _tap(tester, 'Save profile');
    expect(api.profileUpdate, containsPair('date_of_birth', '$year-01-01'));
    expect(api.profileUpdate, containsPair('guardian_consent_confirmed', true));
    expect(api.lastDraft?['answers'], {
      'full_name': 'Saved Name',
      'height_cm': '175',
    });
  });

  testWidgets('Nepali date wheel saves the equivalent English date', (
    tester,
  ) async {
    final api = _IntakeApi()..profileReady = false;
    await _open(tester, api);
    expect(find.text('Example: 2000-05-14 (A.D.)'), findsOneWidget);
    final field = find.widgetWithText(TextFormField, 'Date of birth');
    await tester.enterText(field, '2000-05-14');
    await tester.tap(find.byTooltip('Choose date from calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await _tap(tester, 'Nepali (B.S.)');
    expect(find.textContaining('2000-05-14 A.D.'), findsOneWidget);
    final days = tester.widget<CupertinoPicker>(
      find.byKey(const ValueKey('Nepali day')),
    );
    final previous = days.scrollController!.selectedItem;
    days.scrollController!.jumpToItem(previous == 0 ? 1 : previous - 1);
    await tester.pumpAndSettle();
    await _tap(tester, 'Use date');
    final date = tester.widget<TextFormField>(field).controller!.text;
    expect(date, isNot('2000-05-14'));
    await _tap(tester, 'Save profile');
    expect(api.profileUpdate?['date_of_birth'], date);
  });

  testWidgets('a partial draft cannot be submitted with allergies blank', (
    tester,
  ) async {
    final api = _IntakeApi()..prepareRequestedRevision();
    await _open(tester, api);
    await _tap(tester, 'No allergies');

    await _tap(tester, 'Save profile');
    expect(find.text('Food allergies is required.'), findsOneWidget);
    expect(api.submissions, isEmpty);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(api.lastDraft, isNotNull);
    expect(api.lastDraft?['answers'], isNot(contains('allergies')));
  });

  testWidgets(
    'dietary restrictions is shown, required and can be answered with None',
    (tester) async {
      // A saved draft from before the question was shown has no answer.
      final api = _IntakeApi()
        ..prepareRequestedRevision()
        .._draftRevision = 1;
      api._answers.remove('dietary_restrictions');
      await _open(tester, api);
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

      await _tap(tester, 'Save profile');
      expect(find.text('Dietary restrictions is required.'), findsOneWidget);
      expect(api.submissions, isEmpty);

      await _tap(tester, 'No restrictions');
      expect(restrictions, findsNothing);
      await _tap(tester, 'Save profile');
      expect(api.submissions, hasLength(1));
      expect(api.submissions.single['answers']['dietary_restrictions'], 'None');
    },
  );

  testWidgets('a saved draft shows its dietary restrictions answer', (
    tester,
  ) async {
    final api = _IntakeApi()..prepareRequestedRevision();
    api._answers['dietary_restrictions'] = 'Gluten-free';
    await _open(tester, api);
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
    expect(find.byKey(const ValueKey('dietary_restrictions')), findsNothing);
    expect(
      tester
          .widget<FilterChip>(
            find.widgetWithText(FilterChip, 'No restrictions'),
          )
          .selected,
      isTrue,
    );
  });

  testWidgets(
    'compact dark intake uses the shared input theme and saves None',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _IntakeApi().._answers['gender'] = 'Male';
      final theme = AppTheme.dark;
      await _open(tester, api, theme: theme);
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
      final height = find.byKey(const ValueKey('height_cm'));
      await tester.ensureVisible(height);
      await tester.tap(height);
      await tester.pumpAndSettle();
      final labelInset =
          tester.getTopLeft(find.text('Height (cm) *')).dx -
          tester.getTopLeft(height).dx;
      await tester.enterText(height, '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      // The BMI interpretation expands the card once both values are valid.
      await tester.pumpAndSettle();

      final goals = find.byKey(const ValueKey('fitness_goals'));
      final medicalHistory = find.byKey(const ValueKey('medical_history'));
      await tester.ensureVisible(goals);
      final goalsDecoration = tester
          .widget<InputDecorator>(
            find.descendant(of: goals, matching: find.byType(InputDecorator)),
          )
          .decoration;
      expect(
        goalsDecoration.labelText,
        'Main goal, specific concerns, or challenges',
      );
      expect(goalsDecoration.prefixIcon, isA<Icon>());
      expect(goalsDecoration.fillColor, theme.inputDecorationTheme.fillColor);
      expect(
        goalsDecoration.enabledBorder,
        theme.inputDecorationTheme.enabledBorder,
      );
      expect(
        goalsDecoration.focusedBorder,
        theme.inputDecorationTheme.focusedBorder,
      );
      final goalsLabel = find.text(
        'Main goal, specific concerns, or challenges',
      );
      final inlineY = tester.getCenter(goalsLabel).dy;
      await tester.tap(goals);
      await tester.pumpAndSettle();
      expect(tester.getCenter(goalsLabel).dy, lessThan(inlineY));
      expect(
        tester.getTopLeft(goalsLabel).dx - tester.getTopLeft(goals).dx,
        closeTo(labelInset, 0.5),
      );
      await tester.enterText(goals, 'Build stamina');
      await tester.ensureVisible(medicalHistory);
      await tester.tap(medicalHistory);
      await tester.pumpAndSettle();
      expect(find.text('e.g. Asthma'), findsOneWidget);
      expect(find.text('Save draft'), findsNothing);
      await _tap(tester, 'No medical history');
      expect(medicalHistory, findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(
        api.lastDraft?['answers'],
        containsPair('medical_history', 'None'),
      );
      expect(find.text('Draft saved'), findsOneWidget);

      await _tap(tester, 'No medical history');
      expect(medicalHistory, findsOneWidget);
    },
  );

  testWidgets('feet and inches update BMI and save as centimeters', (
    tester,
  ) async {
    final api = _IntakeApi();
    await _open(tester, api);
    await _tap(tester, 'ft and in');
    expect(find.text('e.g. 5'), findsOneWidget);
    expect(find.text('e.g. 7'), findsOneWidget);
    final feet = find.byKey(const ValueKey('height_feet'));
    final inches = find.byKey(const ValueKey('height_inches'));
    await tester.enterText(feet, '5');
    await tester.enterText(inches, '12');
    await tester.enterText(find.byKey(const ValueKey('weight_kg')), '65.5');
    await _tap(tester, 'Save profile');
    expect(find.text('Use whole feet and inches under 12.'), findsOneWidget);
    expect(api.lastDraft, isNull);
    await tester.enterText(inches, '7');
    await tester.pumpAndSettle();
    expect(find.text('22.6 kg/m²'), findsOneWidget);
    await _tap(tester, 'cm');
    expect(find.text('170.18'), findsOneWidget);
    await _tap(tester, 'ft and in');
    expect(tester.widget<TextFormField>(feet).controller?.text, '5');
    await _tap(tester, 'Save profile');
    expect(api.lastDraft?['answers'], {
      'full_name': 'Saved Name',
      'height_cm': '170.18',
      'weight_kg': '65.5',
    });
  });

  testWidgets('autosave preserves newer input while a draft write is pending', (
    tester,
  ) async {
    final firstWrite = Completer<void>();
    final api = _IntakeApi()..holdNextDraft = firstWrite.future;
    await _open(tester, api);
    final height = find.byKey(const ValueKey('height_cm'));
    final weight = find.byKey(const ValueKey('weight_kg'));
    await tester.enterText(height, '175');
    await tester.enterText(weight, '65');
    await tester.pump(const Duration(milliseconds: 600));
    expect(api.draftWrites, isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.draftWrites, hasLength(1));
    expect(find.text('Saving draft…'), findsOneWidget);

    await tester.enterText(weight, '67');
    await tester.pump(const Duration(milliseconds: 700));
    expect(api.draftWrites, hasLength(1));
    firstWrite.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(weight).controller?.text, '67');

    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(api.draftWrites, hasLength(2));
    expect(api.draftWrites.first['expected_draft_revision'], 1);
    expect(api.lastDraft?['expected_draft_revision'], 2);
    expect(api.lastDraft?['answers'], {
      'full_name': 'Saved Name',
      'height_cm': '175',
      'weight_kg': '67',
    });
    expect(find.text('Draft saved'), findsOneWidget);
  });

  testWidgets('shows a retry only after an automatic draft save fails', (
    tester,
  ) async {
    final api = _IntakeApi()..failNextDraft = true;
    await _open(tester, api);
    expect(find.text('Retry autosave'), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(api.lastDraft, isNull);

    await _tap(tester, 'Retry autosave');
    expect(api.lastDraft?['answers'], {
      'full_name': 'Saved Name',
      'height_cm': '175',
    });
    expect(find.text('Draft saved'), findsOneWidget);
    expect(find.text('Retry autosave'), findsNothing);
  });

  testWidgets('leaving with unsaved personal details keeps edits on cancel', (
    tester,
  ) async {
    final api = _IntakeApi()..profileReady = false;
    await _open(tester, api, fromHome: true);
    await _tap(tester, 'Open intake');
    final date = find.widgetWithText(TextFormField, 'Date of birth');
    await tester.enterText(date, '2000-05-14');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await _tap(tester, 'Keep editing');
    expect(tester.widget<TextFormField>(date).controller?.text, '2000-05-14');
    await _tap(tester, 'Save profile');
    expect(api.profileUpdate?['date_of_birth'], '2000-05-14');
  });

  testWidgets('going back saves pending edits before closing the intake', (
    tester,
  ) async {
    final api = _IntakeApi();
    await _open(tester, api, fromHome: true);
    await _tap(tester, 'Open intake');
    await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
    await tester.pump();
    expect(api.lastDraft, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open intake'), findsOneWidget);
    expect(api.lastDraft?['answers'], {
      'full_name': 'Saved Name',
      'height_cm': '175',
    });
  });

  testWidgets(
    'retries resubmission with the same request ID after a lost response',
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api);
      expect(find.text('Pending information'), findsOneWidget);
      expect(
        find.text('Main goal, specific concerns, or challenges'),
        findsOneWidget,
      );
      expect(find.text('Step 1 of 3'), findsNothing);
      expect(find.text('Next'), findsNothing);
      expect(find.text('Personal details and measurements'), findsOneWidget);
      expect(find.text('Food and dietary habits'), findsOneWidget);
      final goals = find.byKey(const ValueKey('fitness_goals'));
      await tester.ensureVisible(goals);
      await tester.enterText(goals, 'Improve endurance');
      await tester.pumpAndSettle();
      await _tap(tester, 'Save profile');
      await _tap(tester, 'Save profile');
      expect(api.submissions, hasLength(2));
      expect(api.submissions.first, api.submissions.last);
      expect(api.submissions.last['expected_version'], 1);
      expect(api.submissions.last['answers']['waist_cm'], '78');
      expect(
        api.submissions.last['request_id'],
        matches(RegExp(r'^[a-f0-9]{32}$')),
      );
      expect(find.text('Profile updated'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Profile updated'), findsNothing);
    },
  );

  testWidgets('prefills a height saved when onboarding was skipped', (
    tester,
  ) async {
    final api = _IntakeApi()
      .._draftRevision = 0
      ..onboarding = {'status': 'skipped', 'heightCm': 175};
    await _open(tester, api);
    expect(find.text('175'), findsOneWidget);
    expect(
      find.text('Enter your height and weight to see your estimate.'),
      findsOneWidget,
    );
  });

  testWidgets('prefills onboarding values only for an untouched intake', (
    tester,
  ) async {
    final api = _IntakeApi()
      .._draftRevision = 0
      ..onboarding = {'status': 'completed', 'heightCm': 175, 'weightKg': 70};
    await _open(tester, api);
    expect(find.text('22.9 kg/m²'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('weight_kg')), '75');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(api.lastDraft?['answers'], containsPair('weight_kg', '75'));

    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, api);
    expect(find.text('75'), findsOneWidget);
    expect(find.text('24.5 kg/m²'), findsOneWidget);
  });
}

Future<void> _open(
  WidgetTester tester,
  _IntakeApi api, {
  bool fromHome = false,
  ThemeData? theme,
}) async {
  const editor = ClientDetailsForm(clientId: 'client-1');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        intakeWorkspaceRepositoryProvider.overrideWithValue(api.repository),
        authorizationRepositoryProvider.overrideWithValue(_ProfileApi(api)),
      ],
      child: MaterialApp(
        theme: theme,
        home: fromHome
            ? Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context)
                        .push<void>(MaterialPageRoute(builder: (_) => editor)),
                    child: const Text('Open intake'),
                  ),
                ),
              )
            : editor,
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

class _ProfileApi extends Fake implements AuthorizationRepository {
  _ProfileApi(this.api);

  final _IntakeApi api;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    expect(path, 'profile/me');
    if (method == 'PATCH') {
      api.profileUpdate = data;
      api.profileReady = true;
    }
    return {
      'account': {
        'id': 'client-1',
        'full_name': 'Saved Name',
        'email': 'client@example.test',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-11-27T00:00:00Z',
        'updated_at': '2026-11-27T00:00:00Z',
        if (api.profileReady) 'date_of_birth': '2000-01-01',
        ...?api.profileUpdate,
      },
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
  Future<void>? holdNextDraft;
  bool failNextDraft = false;
  final draftWrites = <Map<String, dynamic>>[];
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
      'contact_phone': '+977 9800000000',
      'gender': 'Male',
      'current_country': 'Nepal',
      'emergency_contact_phone': '+977 9800000001',
      'package_choice': 'basic',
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
      final draft = Map<String, dynamic>.from(options.data as Map);
      draftWrites.add(draft);
      if (failNextDraft) {
        failNextDraft = false;
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
          ),
        );
        return;
      }
      if (holdNextDraft case final hold?) {
        holdNextDraft = null;
        await hold;
      }
      lastDraft = draft;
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
