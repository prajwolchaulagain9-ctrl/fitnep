import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/view/onboarding/pages/client_onboarding_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets(
    'a new minor can save personal, training and health details before choosing a package',
    (tester) async {
      final api = _ProfileApi();
      final router = await _open(tester, api);
      expect(find.textContaining('Step 1 of 6'), findsOneWidget);
      await _tap(tester, 'Next');
      expect(find.text('Enter your date of birth.'), findsOneWidget);

      final year = DateTime.now().toUtc().year - 17;
      final date = find.widgetWithText(TextFormField, 'Date of birth');
      await tester.enterText(date, '$year-01-01');
      await tester.pumpAndSettle();
      expect(find.text('Parent or guardian consent'), findsOneWidget);
      await _tap(tester, 'Cancel');
      await _tap(tester, 'Next');
      expect(find.text('Parent or guardian consent'), findsOneWidget);
      expect(api.profileUpdates, isEmpty);
      await _tap(tester, 'Confirm permission');
      expect(find.textContaining('Step 2 of 6'), findsOneWidget);
      expect(
        api.profileUpdates.single,
        containsPair('guardian_consent_confirmed', true),
      );

      await _tap(tester, 'Back');
      await _tap(tester, 'Woman');
      await _tap(tester, 'Next');
      expect(api.profileUpdates.last, containsPair('gender', 'Woman'));

      await _fill(tester, 'height_cm', '10');
      await _fill(tester, 'weight_kg', '70');
      await _tap(tester, 'Next');
      expect(find.text('Enter a value from 30 to 300.'), findsOneWidget);
      await _fill(tester, 'height_cm', '175');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');

      await _fill(tester, 'fitness_goals', 'Build strength');
      await _tap(tester, 'Gym');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Gym name (optional)'),
        'Community Gym',
      );
      await _tap(tester, 'Beginner');
      await _tap(tester, 'Mon');
      await _tap(tester, 'Thu');
      await _tap(tester, '45 min');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Workout plan notes (optional)'),
        'Practice the main lifts.',
      );
      await _tap(tester, 'Next');

      await _tap(tester, 'No medical history');
      await _tap(tester, 'Next');
      await _tap(tester, 'No allergies');
      await _tap(tester, 'No restrictions');
      await _fill(tester, 'food_preferences', 'Dal bhat');
      await _tap(tester, 'Next');
      expect(find.text('Your workout plan'), findsOneWidget);
      expect(find.textContaining('Mon, Thu'), findsOneWidget);
      expect(find.text('Measurements and BMI'), findsOneWidget);
      expect(find.textContaining('No dietary restrictions'), findsOneWidget);
      final editNutrition = find.byTooltip('Edit nutrition');
      await tester.ensureVisible(editNutrition);
      await tester.tap(editNutrition);
      await tester.pumpAndSettle();
      expect(find.textContaining('Step 5 of 6'), findsOneWidget);
      await _fill(tester, 'food_preferences', 'Dal bhat and fruit');
      await _tap(tester, 'Return to review');
      expect(find.textContaining('Step 6 of 6'), findsOneWidget);
      expect(find.textContaining('Dal bhat and fruit'), findsOneWidget);
      expect(api.workspace.submitted, 0);
      await _tap(tester, 'Finish setup');
      expect(find.text('Package selection'), findsOneWidget);
      expect(api.status, 'completed');
      expect(api.workspace.submitted, 1);
      expect(
        api.workspace.answers,
        containsPair(IntakeField.gymName, 'Community Gym'),
      );
      expect(
        api.workspace.answers,
        containsPair(IntakeField.workoutDays, 'Mon, Thu'),
      );
      expect(
        api.workspace.answers,
        containsPair(IntakeField.workoutPlan, 'Practice the main lifts.'),
      );

      router.go(AppRoutes.ownProfile);
      await tester.pumpAndSettle();
      expect(find.text('My profile'), findsOneWidget);
      expect(find.textContaining('Step '), findsNothing);
      expect(
        find.widgetWithText(TextFormField, 'Date of birth'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Woman'))
            .selected,
        isTrue,
      );
      expect(find.text('Community Gym'), findsOneWidget);
      expect(find.text('Dal bhat and fruit'), findsOneWidget);
      await _fill(tester, 'weight_kg', '73');
      await _tap(tester, 'Home');
      await _tap(tester, 'Save profile');
      expect(api.workspace.answers, containsPair(IntakeField.weight, '73'));
      expect(
        api.workspace.answers,
        containsPair(IntakeField.trainingLocation, 'Home'),
      );
      expect(api.workspace.answers, isNot(contains(IntakeField.gymName)));
    },
  );

  testWidgets('setup actions stay visible on a short phone in dark mode', (
    tester,
  ) async {
    await _open(tester, _ProfileApi(), theme: AppTheme.dark);
    tester.view.physicalSize = const Size(320, 440);
    await tester.pumpAndSettle();
    final next = find.text('Next');
    expect(next.hitTestable(), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    final startingPosition = tester.getCenter(next);
    final progress = find.textContaining('Step 1 of 6');
    final progressPosition = tester.getCenter(progress);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -170),
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(next), startingPosition);
    expect(tester.getCenter(progress), progressPosition);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening the keyboard preserves focus and entered text', (
    tester,
  ) async {
    await _open(tester, _ProfileApi(), theme: AppTheme.dark);
    final date = find.widgetWithText(TextFormField, 'Date of birth');
    await tester.enterText(date, '2000-05');
    final editable = find.descendant(
      of: date,
      matching: find.byType(EditableText),
    );
    final editing = tester.state<EditableTextState>(editable);
    expect(editing.widget.focusNode.hasFocus, isTrue);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.state<EditableTextState>(editable), same(editing));
    expect(editing.widget.focusNode.hasFocus, isTrue);
    expect(editing.widget.controller.text, '2000-05');
    expect(tester.takeException(), isNull);
  });

  testWidgets('finishes a saved intake without submitting it again', (
    tester,
  ) async {
    final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
    await api.workspace.submit('client-1', (
      answers: {
        IntakeField.height: '175.26',
        IntakeField.weight: '70.5',
        IntakeField.goals: 'Stay active',
        IntakeField.medicalHistory: 'None',
        IntakeField.allergies: 'None',
        IntakeField.restrictions: 'None',
        IntakeField.foodPreferences: 'Dal bhat',
      },
      version: 0,
      draftRevision: 0,
    ), 'previous-attempt');
    await _open(tester, api);
    expect(find.textContaining('Step 6 of 6'), findsOneWidget);
    await _tap(tester, 'Finish setup');
    expect(find.text('Package selection'), findsOneWidget);
    expect(api.status, 'completed');
    expect(api.workspace.submitted, 1);
  });

  testWidgets(
    'skipping keeps the saved draft and lets the client resume later',
    (tester) async {
      final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
      await _open(tester, api);
      await _tap(tester, 'Next');
      await _fill(tester, 'height_cm', '175');
      await _fill(tester, 'weight_kg', '70');
      await _tap(tester, 'Skip for now');
      expect(find.text('Package selection'), findsOneWidget);
      expect(api.status, 'skipped');
      expect(api.workspace.answers, containsPair(IntakeField.height, '175'));
      await _tap(tester, 'Resume setup');
      expect(find.textContaining('Step 3 of 6'), findsOneWidget);
      await _tap(tester, 'Back');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
    },
  );
}

Future<void> _fill(WidgetTester tester, String key, String value) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<GoRouter> _open(
  WidgetTester tester,
  _ProfileApi profile, {
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(375, 680);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final router = GoRouter(
    initialLocation: AppRoutes.clientOnboarding,
    routes: [
      GoRoute(
        path: AppRoutes.clientOnboarding,
        name: AppRoutes.clientOnboardingName,
        builder: (_, _) => const ClientOnboardingPage(clientId: 'client-1'),
      ),
      GoRoute(
        path: AppRoutes.clientPackages,
        name: AppRoutes.clientPackagesName,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Package selection')),
          body: TextButton(
            onPressed: () => context.pushNamed(AppRoutes.clientOnboardingName),
            child: const Text('Resume setup'),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.ownProfile,
        builder: (_, _) => const ProfilePage(clientId: 'client-1'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(profile),
        intakeWorkspaceRepositoryProvider.overrideWithValue(profile.workspace),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

class _ProfileApi extends Fake implements AuthorizationRepository {
  _ProfileApi() {
    workspace = _Workspace(profile);
  }

  final profile = <String, dynamic>{
    'id': 'client-1',
    'full_name': 'Asha Sharma',
    'role': 'client',
    'email': 'asha@example.test',
    'account_status': 'active',
    'created_at': '2026-11-20T00:00:00Z',
    'updated_at': '2026-11-20T00:00:00Z',
  };
  final profileUpdates = <Map<String, dynamic>>[];
  late final _Workspace workspace;
  String status = 'required';

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    if (path == 'profile/me/onboarding') {
      expect(data!['expected_client_id'], 'client-1');
      if (data['status'] == 'completed') {
        expect(
          data['heightCm'],
          double.parse(workspace.answers[IntakeField.height]!),
        );
        expect(
          data['weightKg'],
          double.parse(workspace.answers[IntakeField.weight]!),
        );
      }
      status = data['status'] as String;
    } else {
      expect(path, 'profile/me');
      if (method == 'PATCH') {
        expect(data!['expected_client_id'], 'client-1');
        profileUpdates.add(data);
        profile.addAll(data);
      }
    }
    return {
      'account': Map<String, dynamic>.from(profile),
      'onboarding': {'status': status},
    };
  }
}

class _Workspace extends Fake implements IntakeWorkspaceRepository {
  _Workspace(this.profile);

  final Map<String, dynamic> profile;
  Map<IntakeField, String> answers = {};
  int draftRevision = 0;
  int submitted = 0;
  ClientIntake? latest;

  @override
  Future<IntakeFormWorkspace> load(String uid) async => IntakeFormWorkspace(
    answers: answers,
    version: submitted,
    draftRevision: draftRevision,
    profileReady: profile['date_of_birth'] != null,
    latest: latest,
  );

  @override
  Future<IntakeFormWorkspace> saveDraft(
    String uid,
    IntakeFormChange change,
  ) async {
    expect(profile['date_of_birth'], isNotNull);
    answers = change.answers;
    draftRevision++;
    return load(uid);
  }

  @override
  Future<IntakeFormWorkspace> submit(
    String uid,
    IntakeFormChange change,
    String requestId,
  ) async {
    expect(change.version, submitted);
    expect(change.draftRevision, draftRevision);
    answers = change.answers;
    submitted++;
    draftRevision = 0;
    latest = ClientIntake(
      version: submitted,
      clientId: uid,
      allergies: [],
      medicalConditions: [],
      sections: [],
      submittedAt: null,
      updatedAt: null,
    );
    return load(uid);
  }
}
