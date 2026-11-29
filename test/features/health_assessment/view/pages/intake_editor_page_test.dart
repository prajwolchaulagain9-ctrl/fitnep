import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/app/theme/app_theme.dart';
import 'package:fitnep/features/authorization/model/authorization_repository.dart';
import 'package:fitnep/features/health_assessment/model/intake_workspace_repository.dart';
import 'package:fitnep/features/health_assessment/view/pages/intake_editor_page.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'direct entry opens the form and verifies age on the first save',
    (tester) async {
      final api = _IntakeApi()..profileReady = false;
      await _open(tester, api);
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await _tap(tester, 'Next');
      expect(find.text('Confirm your date of birth'), findsOneWidget);
      expect(api.lastDraft, isNull);
      await _tap(tester, 'Cancel');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');
      final year = DateTime.now().toUtc().year - 17;
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Date of birth'),
        '$year-01-01',
      );
      await _tap(tester, 'Save and continue');
      expect(find.text('Parent or guardian consent'), findsOneWidget);
      expect(api.lastDraft, isNull);
      await _tap(tester, 'Confirm permission');
      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(api.profileUpdate, {
        'expected_client_id': 'client-1',
        'date_of_birth': '$year-01-01',
        'guardian_consent_confirmed': true,
      });
      expect(api.lastDraft?['answers'], {
        'height_cm': '175',
        'weight_kg': '70',
      });
    },
  );

  testWidgets('Nepali date wheel saves the equivalent English date', (
    tester,
  ) async {
    final api = _IntakeApi()..profileReady = false;
    await _open(tester, api);
    await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
    await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
    await _tap(tester, 'Next');
    expect(find.text('Example: 2000-05-14 (A.D.)'), findsOneWidget);
    final field = find.widgetWithText(TextFormField, 'Date of birth');
    await tester.enterText(field, '2019-05-14');
    await tester.tap(find.byTooltip('Choose date from calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await _tap(tester, 'Nepali (B.S.)');
    expect(find.text('2019-05-14 A.D.  /  2076-01-31 B.S.'), findsOneWidget);
    final days = tester.widget<CupertinoPicker>(
      find.byKey(const ValueKey('Nepali day')),
    );
    days.scrollController!.jumpToItem(29);
    await tester.pumpAndSettle();
    expect(find.text('2019-05-13 A.D.  /  2076-01-30 B.S.'), findsOneWidget);
    await _tap(tester, 'Use date');
    expect(find.text('2019-05-13'), findsOneWidget);
    await _tap(tester, 'Save and continue');
    expect(find.text('Parent or guardian consent'), findsOneWidget);
    await _tap(tester, 'Confirm permission');
    expect(api.profileUpdate?['date_of_birth'], '2019-05-13');
    expect(api.profileUpdate?['guardian_consent_confirmed'], true);
  });

  testWidgets('a partial draft cannot be submitted with allergies blank', (
    tester,
  ) async {
    final api = _IntakeApi()..prepareRequestedRevision();
    await _open(tester, api);
    await _tap(tester, 'No allergies');

    await _tap(tester, 'Save changes');
    expect(find.text('Food allergies is required.'), findsOneWidget);
    expect(api.submissions, isEmpty);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(api.lastDraft, isNotNull);
    expect(api.lastDraft?['answers'], isNot(contains('allergies')));
  });

  testWidgets(
    'compact dark intake uses the shared input theme and saves None',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _IntakeApi();
      final theme = AppTheme.dark;
      await _open(tester, api, theme: theme);
      final height = find.byKey(const ValueKey('height_cm'));
      await tester.tap(height);
      await tester.pumpAndSettle();
      final labelInset =
          tester.getTopLeft(find.text('Height (cm)')).dx -
          tester.getTopLeft(height).dx;
      await tester.enterText(height, '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await _tap(tester, 'Next');

      final goals = find.byKey(const ValueKey('fitness_goals'));
      final medicalHistory = find.byKey(const ValueKey('medical_history'));
      final goalsDecoration = tester
          .widget<InputDecorator>(
            find.descendant(of: goals, matching: find.byType(InputDecorator)),
          )
          .decoration;
      expect(goalsDecoration.labelText, 'Fitness goals');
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
      final goalsLabel = find.text('Fitness goals');
      final inlineY = tester.getCenter(goalsLabel).dy;
      await tester.tap(goals);
      await tester.pumpAndSettle();
      expect(tester.getCenter(goalsLabel).dy, lessThan(inlineY));
      expect(
        tester.getTopLeft(goalsLabel).dx - tester.getTopLeft(goals).dx,
        closeTo(labelInset, 0.5),
      );
      await tester.tap(medicalHistory);
      await tester.pumpAndSettle();
      expect(tester.getCenter(goalsLabel).dy, closeTo(inlineY, 0.5));
      expect(find.text('e.g. Asthma'), findsOneWidget);
      await tester.enterText(goals, 'Build stamina');
      await tester.tap(medicalHistory);
      await tester.pumpAndSettle();
      expect(tester.getCenter(goalsLabel).dy, lessThan(inlineY));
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
    await _tap(tester, 'Next');
    expect(find.text('Use whole feet and inches under 12.'), findsOneWidget);
    expect(api.lastDraft, isNull);
    await tester.enterText(inches, '7');
    await tester.pumpAndSettle();
    expect(find.text('22.6 kg/m²'), findsOneWidget);
    await _tap(tester, 'cm');
    expect(find.text('170.18'), findsOneWidget);
    await _tap(tester, 'ft and in');
    expect(tester.widget<TextFormField>(feet).controller?.text, '5');
    await _tap(tester, 'Next');
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(api.lastDraft?['answers'], {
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
    expect(api.lastDraft?['answers'], {'height_cm': '175', 'weight_kg': '67'});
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
    expect(api.lastDraft?['answers'], {'height_cm': '175'});
    expect(find.text('Draft saved'), findsOneWidget);
    expect(find.text('Retry autosave'), findsNothing);
  });

  testWidgets('back leaves normally before the date-of-birth prompt is shown', (
    tester,
  ) async {
    final api = _IntakeApi()
      ..profileReady = false
      .._draftRevision = 0;
    await _open(tester, api, fromHome: true);
    await _tap(tester, 'Open intake');
    await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Open intake'), findsOneWidget);
    expect(find.text('Unsaved intake changes'), findsNothing);
    expect(find.text('Keep editing'), findsNothing);
    expect(find.text('Confirm date of birth'), findsNothing);
    expect(api.profileUpdate, isNull);
  });

  testWidgets('leaving with an unverified draft offers a way to keep edits', (
    tester,
  ) async {
    final api = _IntakeApi()
      ..profileReady = false
      .._draftRevision = 0;
    await _open(tester, api, fromHome: true);
    await _tap(tester, 'Open intake');
    expect(
      find.text('Confirm your date of birth to enable autosave.'),
      findsOneWidget,
    );
    final height = find.byKey(const ValueKey('height_cm'));
    await tester.enterText(height, '175');
    await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
    await _tap(tester, 'Next');
    expect(find.text('Confirm your date of birth'), findsOneWidget);
    await _tap(tester, 'Cancel');
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Unsaved intake changes'), findsOneWidget);
    expect(api.lastDraft, isNull);
    await _tap(tester, 'Keep editing');
    expect(tester.widget<TextFormField>(height).controller?.text, '175');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, 'Confirm date of birth');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Date of birth'),
      '2000-05-14',
    );
    await _tap(tester, 'Save and continue');
    expect(find.text('Open intake'), findsOneWidget);
    expect(api.lastDraft?['answers'], {'height_cm': '175', 'weight_kg': '70'});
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
    expect(api.lastDraft?['answers'], {'height_cm': '175'});
  });

  testWidgets(
    'retries resubmission with the same request ID after a lost response',
    (tester) async {
      final api = _IntakeApi()..prepareRequestedRevision();
      await _open(tester, api);
      expect(find.text('Pending information'), findsOneWidget);
      expect(find.text('Update your goals.'), findsOneWidget);
      expect(find.text('Step 1 of 3'), findsNothing);
      expect(find.text('Next'), findsNothing);
      expect(find.text('Measurements and BMI'), findsOneWidget);
      expect(find.text('Food and dietary information'), findsOneWidget);
      final goals = find.byKey(const ValueKey('fitness_goals'));
      await tester.ensureVisible(goals);
      await tester.enterText(goals, 'Improve endurance');
      await tester.pumpAndSettle();
      await _tap(tester, 'Save changes');
      await _tap(tester, 'Save changes');
      expect(api.submissions, hasLength(2));
      expect(api.submissions.first, api.submissions.last);
      expect(api.submissions.last['expected_version'], 1);
      expect(api.submissions.last['answers']['waist_cm'], '78');
      expect(
        api.submissions.last['request_id'],
        matches(RegExp(r'^[a-f0-9]{32}$')),
      );
      expect(find.text('Intake updated'), findsOneWidget);
      expect(find.text('Submitted version 2'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Intake updated'), findsNothing);
    },
  );

  testWidgets(
    'an unpaid client can complete steps and resume the saved draft',
    (tester) async {
      final api = _IntakeApi()..membershipActive = false;
      await _open(tester, api);
      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(find.byKey(const ValueKey('full_name')), findsNothing);
      expect(find.byKey(const ValueKey('waist_cm')), findsNothing);
      expect(find.byKey(const ValueKey('hip_cm')), findsNothing);
      expect(find.byKey(const ValueKey('chest_cm')), findsNothing);
      expect(find.text('e.g. 170'), findsOneWidget);
      expect(find.text('e.g. 65.5'), findsOneWidget);
      expect(find.byIcon(Icons.height_rounded), findsOneWidget);
      expect(find.byIcon(Icons.monitor_weight_outlined), findsOneWidget);
      expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
      expect(
        find.text('Enter your height and weight to see your estimate.'),
        findsOneWidget,
      );
      await _tap(tester, 'Next');
      expect(find.text('Height (cm) is required.'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await tester.pump();
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');
      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(api.lastDraft?['answers'], {
        'height_cm': '175',
        'weight_kg': '70',
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api);
      expect(find.text('Step 2 of 3'), findsOneWidget);
      await _tap(tester, 'Back');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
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
    await _tap(tester, 'Back');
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
  const editor = IntakeEditorPage(clientId: 'client-1');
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
      'allergies': 'None',
      'dietary_restrictions': 'None',
      'food_preferences': 'Rice',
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
