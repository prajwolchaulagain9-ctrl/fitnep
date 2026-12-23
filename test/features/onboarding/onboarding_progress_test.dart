import 'package:fitnep/model/onboarding/onboarding_journey.dart';
import 'package:fitnep/view/onboarding/widgets/onboarding_progress_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Given an API payload with step states, when onboarding progress is parsed, then all three step states are parsed", () {
    final journey = ClientOnboardingJourney.fromJson({
      'current_step': 'intake',
      'completed_count': 3,
      'total': 6,
      'steps': [
        for (final (key, label, state) in [
          ('registration', 'Registration', 'completed'),
          ('package', 'Package Selected', 'completed'),
          ('payment', 'Payment Verified', 'completed'),
          ('intake', 'Intake Submitted', 'in_progress'),
          ('consultation', 'Consultation Scheduled', 'not_started'),
          ('plan', 'Plan Published', 'not_started'),
        ])
          {'key': key, 'label': label, 'state': state},
      ],
    });

    expect(journey.completedCount, 3);
    expect(journey.currentStep?.label, 'Intake Submitted');
    expect(journey.steps[3].state, OnboardingStepState.inProgress);
    expect(journey.steps[4].state, OnboardingStepState.notStarted);
  });

  testWidgets(
    "Given onboarding progress, when it renders, then it renders six steps with their status labels",
    (tester) async {
      final journey = ClientOnboardingJourney.fromJson({
        'current_step': 'payment',
        'completed_count': 2,
        'total': 6,
        'steps': [
          for (final (key, label, state) in [
            ('registration', 'Registration', 'completed'),
            ('package', 'Package Selected', 'completed'),
            ('payment', 'Payment Verified', 'in_progress'),
            ('intake', 'Intake Submitted', 'not_started'),
            ('consultation', 'Consultation Scheduled', 'not_started'),
            ('plan', 'Plan Published', 'not_started'),
          ])
            {'key': key, 'label': label, 'state': state},
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: OnboardingProgressPanel(journey: journey)),
        ),
      );

      expect(find.text('2 of 6 steps completed.'), findsOneWidget);
      for (final label in [
        'Registration',
        'Package Selected',
        'Payment Verified',
        'Intake Submitted',
        'Consultation Scheduled',
        'Plan Published',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('In progress'), findsOneWidget);
      expect(find.text('Not started'), findsNWidgets(3));
    },
  );

  testWidgets(
    "Given all six onboarding steps finish, when progress renders, then the onboarding complete state shows",
    (tester) async {
      final journey = ClientOnboardingJourney.fromJson({
        'current_step': 'plan',
        'completed_count': 6,
        'total': 6,
        'steps': [
          for (final (key, label, state) in [
            ('registration', 'Registration', 'completed'),
            ('package', 'Package Selected', 'completed'),
            ('payment', 'Payment Verified', 'completed'),
            ('intake', 'Intake Submitted', 'completed'),
            ('consultation', 'Consultation Scheduled', 'completed'),
            ('plan', 'Plan Published', 'completed'),
          ])
            {'key': key, 'label': label, 'state': state},
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: OnboardingProgressPanel(journey: journey)),
        ),
      );

      expect(journey.isComplete, isTrue);
      expect(find.text('All 6 steps completed.'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        1.0,
      );
      expect(find.text('Completed'), findsNWidgets(6));
    },
  );

  testWidgets(
    "Given an assigned viewer, when onboarding progress is read, then the assignment-scoped provider is read",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assignedOnboardingJourneyProvider.overrideWith(
              (ref, clientId) async => ClientOnboardingJourney.fromJson({
                'current_step': 'plan',
                'completed_count': 4,
                'total': 6,
                'steps': [
                  for (final (key, label, state) in [
                    ('registration', 'Registration', 'completed'),
                    ('package', 'Package Selected', 'completed'),
                    ('payment', 'Payment Verified', 'completed'),
                    ('intake', 'Intake Submitted', 'completed'),
                    ('consultation', 'Consultation Scheduled', 'not_started'),
                    ('plan', 'Plan Published', 'in_progress'),
                  ])
                    {'key': key, 'label': label, 'state': state},
                ],
              }),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ClientOnboardingProgressCard(
                clientId: 'client-1',
                assigned: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('4 of 6 steps completed.'), findsOneWidget);
      expect(find.text('Plan Published'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);

      // Dispose the card so its refresh timer does not outlive the test.
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  ClientOnboardingJourney journeyWithIntake({
    String state = 'in_progress',
    bool redacted = false,
  }) => ClientOnboardingJourney.fromJson({
    'current_step': 'intake',
    'completed_count': 3,
    'total': 6,
    'steps': [
      for (final (key, label, stepState) in [
        ('registration', 'Registration', 'completed'),
        ('package', 'Package Selected', 'completed'),
        ('payment', 'Payment Verified', 'completed'),
        ('intake', 'Intake Submitted', state),
        ('consultation', 'Consultation Scheduled', 'not_started'),
        ('plan', 'Plan Published', 'not_started'),
      ])
        {
          'key': key,
          'label': label,
          'state': stepState,
          if (redacted && key == 'intake') 'redacted': true,
        },
    ],
  });

  testWidgets(
    "Given the intake stage, when it is opened, then the health intake form opens",
    (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnboardingProgressPanel(
              journey: journeyWithIntake(),
              onOpenIntake: () => opened++,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Intake Submitted'));
      await tester.pump();

      expect(opened, 1);
    },
  );

  testWidgets(
    "Given the six onboarding stages, when links are checked, then only the intake stage links to the form",
    (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnboardingProgressPanel(
              journey: journeyWithIntake(),
              onOpenIntake: () => opened++,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Consultation Scheduled'));
      await tester.pump();

      expect(opened, 0);
    },
  );

  testWidgets(
    "Given a redacted intake step, when it is opened, then it cannot be opened",
    (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnboardingProgressPanel(
              journey: journeyWithIntake(redacted: true),
              onOpenIntake: () => opened++,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Intake Submitted'));
      await tester.pump();

      expect(opened, 0);
    },
  );
}
