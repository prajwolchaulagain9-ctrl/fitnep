import 'package:flutter/material.dart';

import '../../../model/health_assessment/client_intake_form.dart';
import '../../onboarding/widgets/journey_step_heading.dart';

enum ClientJourneyStep {
  about('About you'),
  measurements('Measurements', IntakeStep.measurements),
  health('Health history', IntakeStep.health),
  training('Training', IntakeStep.training),
  food('Nutrition', IntakeStep.food),
  review('Review');

  const ClientJourneyStep(this.label, [this.section]);

  final String label;
  final IntakeStep? section;
}

class ClientJourneyProgress extends StatelessWidget {
  const ClientJourneyProgress({super.key, required this.step});

  final ClientJourneyStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final steps = ClientJourneyStep.values;
    final current = step.index + 1;
    return Semantics(
      label: 'Health intake progress',
      value: '${step.label}, step $current of ${steps.length}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step $current of ${steps.length}  ·  ${step.label}',
            style: theme.textTheme.labelLarge?.copyWith(color: colors.primary),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 6,
            children: [
              for (final item in steps)
                Expanded(
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    height: 5,
                    decoration: BoxDecoration(
                      color: item.index <= step.index
                          ? colors.primary
                          : colors.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class ClientJourneyReview extends StatelessWidget {
  const ClientJourneyReview({
    super.key,
    required this.answers,
    required this.personalDetails,
    this.heightInImperial,
    this.onEdit,
  });

  final Map<IntakeField, String> answers;
  final String personalDetails;
  final String? heightInImperial;
  final ValueChanged<ClientJourneyStep>? onEdit;

  String? _describe(IntakeField field, String none) {
    final answer = answers[field];
    return answer?.toLowerCase() == 'none' ? none : answer;
  }

  @override
  Widget build(BuildContext context) {
    final height = answers[IntakeField.height] ?? '';
    final weight = answers[IntakeField.weight] ?? '';
    final bmi = intakeBmi(height, weight);
    final measurements = [
      if (height.isNotEmpty) heightInImperial ?? '$height\u00a0cm',
      if (weight.isNotEmpty) '$weight\u00a0kg',
      if (bmi != null) 'BMI ${bmi.toStringAsFixed(1)}\u00a0kg/m²',
    ].join(' · ');
    final location = [
      answers[IntakeField.trainingLocation],
      answers[IntakeField.gymName],
    ].nonNulls.join(' · ');
    final schedule = [
      answers[IntakeField.workoutDays],
      answers[IntakeField.sessionDuration],
    ].nonNulls.join(' · ');
    final sections = [
      (
        ClientJourneyStep.about,
        Icons.person_outline_rounded,
        'Personal details',
        personalDetails,
      ),
      (
        ClientJourneyStep.measurements,
        Icons.straighten_rounded,
        'Measurements and BMI',
        measurements,
      ),
      (
        ClientJourneyStep.health,
        Icons.medical_services_outlined,
        'Health history',
        _describe(IntakeField.medicalHistory, 'No medical history') ?? '',
      ),
      (
        ClientJourneyStep.training,
        Icons.fitness_center_rounded,
        IntakeStep.training.label,
        [
          if (location.isNotEmpty) location,
          ?answers[IntakeField.trainingExperience],
          if (schedule.isNotEmpty) schedule,
          ?answers[IntakeField.goals],
          ?answers[IntakeField.workoutPlan],
        ].join('\n'),
      ),
      (
        ClientJourneyStep.food,
        Icons.restaurant_menu_rounded,
        'Nutrition',
        [
          ?_describe(IntakeField.allergies, 'No food allergies'),
          ?_describe(IntakeField.restrictions, 'No dietary restrictions'),
          ?answers[IntakeField.foodPreferences],
        ].join('\n'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JourneyStepHeading(
          icon: Icons.checklist_rounded,
          title: 'Review your setup',
          description: 'Check your answers before finishing. You can edit them anytime in My profile.',
        ),
        const SizedBox(height: 18),
        for (final (step, icon, title, summary) in sections)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
              title: Text(title),
              subtitle: summary.isEmpty ? null : Text(summary),
              trailing: IconButton(
                tooltip: 'Edit ${step.label.toLowerCase()}',
                onPressed: onEdit == null ? null : () => onEdit!(step),
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
          ),
      ],
    );
  }
}
