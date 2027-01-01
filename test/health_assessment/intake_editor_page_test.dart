import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/health_assessment/data/intake_workspace_repository.dart';
import 'package:fitnep/health_assessment/screens/intake_editor_page.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await font.load();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  // Food checks depend on this answer. A blank could mean "none" or
  // "forgotten", so the client has to say which.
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

  // The first try may have been saved. Only an identical request with the same
  // ID lets the server avoid a second version.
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
}

Future<void> _open(
  WidgetTester tester,
  _IntakeApi api, {
  bool fromDashboard = false,
  ThemeData? theme,
  double textScale = 1,
}) async {
  const intake = IntakeEditorPage(clientId: 'client-1');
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
