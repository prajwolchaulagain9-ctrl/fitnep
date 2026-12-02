import 'dart:async';

import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/model/packages/payment_models.dart';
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
      final router = await _openIntake(tester, api);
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
      await _tap(tester, 'ft and in');
      await _fill(tester, 'height_feet', '5');
      await _fill(tester, 'height_inches', '9');
      expect(find.text('22.8 kg/m²'), findsOneWidget);
      await _tap(tester, 'Next');

      await _tap(tester, 'No medical history');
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

      await _tap(tester, 'No allergies');
      await _tap(tester, 'No restrictions');
      await _fill(tester, 'food_preferences', 'Dal bhat');
      await _tap(tester, 'Next');
      expect(find.text('Training and goals'), findsOneWidget);
      expect(find.textContaining('Mon, Thu'), findsOneWidget);
      expect(find.textContaining('Beginner'), findsOneWidget);
      expect(find.textContaining('5 ft 9 in'), findsOneWidget);
      expect(find.textContaining('Practice the main lifts.'), findsOneWidget);
      expect(find.textContaining('asha@example.test'), findsOneWidget);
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
      await _tap(tester, 'Finish health intake');
      expect(find.text('Health intake submitted'), findsOneWidget);
      expect(find.text('Choose a program'), findsOneWidget);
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
    await _openIntake(tester, _ProfileApi(), theme: AppTheme.dark);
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
    await _openIntake(tester, _ProfileApi(), theme: AppTheme.dark);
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

  testWidgets('intake actions fit on a narrow phone with large text', (
    tester,
  ) async {
    final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
    await _open(tester, api, theme: AppTheme.light);
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue to health intake');
    await _tap(tester, 'Next');
    final next = find.text('Next');
    final back = find.text('Back');
    expect(
      tester.getTopLeft(back).dy,
      greaterThan(tester.getBottomLeft(next).dy),
    );
    await _tap(tester, 'Back');
    expect(find.textContaining('Step 1 of 6'), findsOneWidget);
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
    await _openIntake(tester, api);
    expect(find.textContaining('Step 6 of 6'), findsOneWidget);
    await _tap(tester, 'Finish health intake');
    expect(find.text('Health intake submitted'), findsOneWidget);
    expect(api.status, 'completed');
    expect(api.workspace.submitted, 1);
    await _tap(tester, 'Go to dashboard');
    expect(find.text('Dashboard'), findsOneWidget);
    expect(api.status, 'completed');
  });

  testWidgets(
    'skipping keeps the saved draft and lets the client resume later',
    (tester) async {
      final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
      await _openIntake(tester, api);
      await _tap(tester, 'Next');
      await _fill(tester, 'height_cm', '175');
      await _fill(tester, 'weight_kg', '70');
      await _tap(tester, 'Do it later');
      expect(find.text('Dashboard'), findsOneWidget);
      expect(api.status, 'skipped');
      expect(api.workspace.answers, containsPair(IntakeField.height, '175'));
      await _tap(tester, 'Resume setup');
      expect(find.textContaining('Step 3 of 6'), findsOneWidget);
      await _tap(tester, 'Back');
      expect(find.text('22.9 kg/m²'), findsOneWidget);
    },
  );

  testWidgets('the intake can return to the journey without skipping setup', (
    tester,
  ) async {
    final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
    await _openIntake(tester, api);
    final name = find.widgetWithText(TextFormField, 'Full name');
    await tester.enterText(name, 'Edited name');
    final back = find.byTooltip('Back to your journey');
    await _tap(tester, 'Do it later');
    expect(find.text('Unsaved changes'), findsOneWidget);
    await _tap(tester, 'Keep editing');
    expect(tester.widget<TextFormField>(name).controller?.text, 'Edited name');
    await tester.tap(back);
    await tester.pumpAndSettle();
    await _tap(tester, 'Discard edits');
    expect(find.text('Your FitNEP journey'), findsOneWidget);
    expect(api.status, 'required');

    await _tap(tester, 'Continue to health intake');
    await _tap(tester, 'Next');
    await _fill(tester, 'height_cm', '175');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Your FitNEP journey'), findsOneWidget);
    expect(api.workspace.answers, containsPair(IntakeField.height, '175'));
    expect(api.status, 'required');
  });

  testWidgets('returning from programs resumes enrollment at payment', (
    tester,
  ) async {
    final api = _ProfileApi();
    await _open(tester, api, theme: AppTheme.dark);
    await _tap(tester, 'Choose a program');
    expect(find.text('Package selection'), findsOneWidget);

    api.memberships = [_membership(MembershipStatus.pending)];
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Continue to payment'), findsNothing);
    expect(
      find.text(
        'Your checkout may have changed. Refresh to see the latest status.',
      ),
      findsOneWidget,
    );
    api.checkout = _checkout();
    await _tap(tester, 'Retry status check');
    await _tap(tester, 'Continue to payment');
    expect(find.text('Checkout for membership-1'), findsOneWidget);

    api.checkout = _checkout(paymentStatus: PaymentStatus.pending);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Proof under review'), findsOneWidget);
    expect(find.text('Payment verified'), findsNothing);
    await _tap(tester, 'View payment');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    api.memberships = [_membership(MembershipStatus.active)];
    await _tap(tester, 'Refresh status');
    expect(find.text('Payment verified'), findsOneWidget);
    await _tap(tester, 'Continue to health intake');
    expect(find.text('A little about you'), findsOneWidget);
    expect(api.status, 'required');
  });

  testWidgets('repeated Next taps during autosave advance only one step', (
    tester,
  ) async {
    final api = _ProfileApi()..profile['date_of_birth'] = '2000-05-14';
    final draft = Completer<void>();
    api.workspace.pendingDraft = draft;
    await _openIntake(tester, api);
    await _tap(tester, 'Next');
    await _fill(tester, 'height_cm', '175');
    await _fill(tester, 'weight_kg', '70');
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Saving draft…'), findsOneWidget);

    final next = find.text('Next');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.tap(next);
    draft.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 3 of 6'), findsOneWidget);
    expect(find.text('No medical history'), findsOneWidget);
    expect(api.workspace.draftRevision, 1);
  });
}

const _program = PackageOption(
  id: 'basic',
  name: 'Basic',
  durationDays: 30,
  priceNpr: 2000,
  features: ['Nutrition guidance'],
);

PackageCheckout _checkout({PaymentStatus? paymentStatus}) => PackageCheckout(
  membershipId: 'membership-1',
  package: _program,
  amountNpr: 2000,
  reference: 'reference',
  qrPayload: '',
  paymentStatus: paymentStatus,
);

PackageMembership _membership(MembershipStatus status) => PackageMembership(
  id: 'membership-1',
  package: _program,
  status: status,
  daysRemaining: 30,
);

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
        builder: (context, _) =>
            Scaffold(appBar: AppBar(title: const Text('Package selection'))),
      ),
      GoRoute(
        path: AppRoutes.clientCheckout,
        name: AppRoutes.clientCheckoutName,
        builder: (_, state) => Scaffold(
          appBar: AppBar(
            title: Text('Checkout for ${state.pathParameters['membershipId']}'),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientHome,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Dashboard')),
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
        packageMembershipsProvider.overrideWith(
          (ref) async => profile.memberships,
        ),
        paymentCheckoutProvider.overrideWith((ref) async => profile.checkout),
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

Future<GoRouter> _openIntake(
  WidgetTester tester,
  _ProfileApi profile, {
  ThemeData? theme,
}) async {
  final router = await _open(tester, profile, theme: theme);
  await _tap(tester, 'Continue to health intake');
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
  List<PackageMembership> memberships = [];
  PackageCheckout? checkout;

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
  Completer<void>? pendingDraft;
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
    await pendingDraft?.future;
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
