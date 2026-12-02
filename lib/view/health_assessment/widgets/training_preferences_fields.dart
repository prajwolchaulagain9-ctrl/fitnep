import 'package:flutter/material.dart';

import '../../../model/health_assessment/client_intake_form.dart';

class TrainingPreferencesFields extends StatelessWidget {
  const TrainingPreferencesFields({
    super.key,
    required this.controllers,
    required this.enabled,
    required this.onChanged,
  });

  final Map<IntakeField, TextEditingController> controllers;
  final bool enabled;
  final ValueChanged<IntakeField> onChanged;

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  void _select(IntakeField field, String value) {
    controllers[field]!.text = value;
    if (field == IntakeField.trainingLocation &&
        (value.isEmpty || value == 'Home')) {
      controllers[IntakeField.gymName]!.clear();
    }
    onChanged(field);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final location = controllers[IntakeField.trainingLocation]!.text;
    final chosenDays = controllers[IntakeField.workoutDays]!.text
        .split(', ')
        .toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Where do you train?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        for (final (choice, description, icon) in const [
          (
            'Gym',
            'Machines, free weights or classes',
            Icons.fitness_center_rounded,
          ),
          ('Home', 'Use the equipment you have', Icons.home_outlined),
          ('Both', 'Train at the gym and at home', Icons.swap_horiz_rounded),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Material(
              color: location == choice
                  ? colors.primaryContainer
                  : colors.surfaceContainerLow,
              animationDuration: const Duration(milliseconds: 180),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: location == choice
                      ? colors.primary
                      : colors.outlineVariant,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(icon, color: colors.primary),
                title: Text(choice),
                subtitle: Text(description),
                selected: location == choice,
                trailing: Icon(
                  location == choice
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                ),
                onTap: enabled
                    ? () => _select(
                        IntakeField.trainingLocation,
                        location == choice ? '' : choice,
                      )
                    : null,
              ),
            ),
          ),
        if (location == 'Gym' || location == 'Both') ...[
          const SizedBox(height: 16),
          TextFormField(
            controller: controllers[IntakeField.gymName],
            enabled: enabled,
            maxLength: IntakeField.gymName.maxLength,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Gym name (optional)',
              hintText: 'e.g. Kathmandu Fitness',
              prefixIcon: Icon(Icons.place_outlined),
              counterText: '',
            ),
            onChanged: (_) => onChanged(IntakeField.gymName),
          ),
        ],
        const SizedBox(height: 20),
        _choices(
          context,
          'Training experience',
          IntakeField.trainingExperience,
          const ['New to training', 'Beginner', 'Intermediate', 'Advanced'],
        ),
        const SizedBox(height: 20),
        Text('Workout days', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final day in _days)
              FilterChip(
                label: Text(day),
                selected: chosenDays.contains(day),
                onSelected: !enabled
                    ? null
                    : (select) {
                        if (select) {
                          chosenDays.add(day);
                        } else {
                          chosenDays.remove(day);
                        }
                        _select(
                          IntakeField.workoutDays,
                          _days.where(chosenDays.contains).join(', '),
                        );
                      },
              ),
          ],
        ),
        const SizedBox(height: 20),
        _choices(
          context,
          'Time per workout',
          IntakeField.sessionDuration,
          const ['30 min', '45 min', '60 min', '90 min or more'],
        ),
        const SizedBox(height: 20),
        TextFormField(
          controller: controllers[IntakeField.workoutPlan],
          enabled: enabled,
          maxLength: IntakeField.workoutPlan.maxLength,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Workout plan notes (optional)',
            hintText: 'e.g. Strength on Monday, cycling on Thursday',
            counterText: '',
          ),
          onChanged: (_) => onChanged(IntakeField.workoutPlan),
        ),
      ],
    );
  }

  Widget _choices(
    BuildContext context,
    String label,
    IntakeField field,
    List<String> values,
  ) {
    final current = controllers[field]!.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final value in values)
              ChoiceChip(
                label: Text(value),
                selected: current == value,
                onSelected: enabled
                    ? (selected) => _select(field, selected ? value : '')
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}
