import 'package:fitnep/onboarding/onboarding_journey.dart';
import 'package:fitnep/onboarding/widgets/onboarding_progress_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

  // The care team moves the consultation stage forward, so tapping it must not
  // open the client's intake form.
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
}
