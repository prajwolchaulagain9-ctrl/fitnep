import 'package:flutter/material.dart';

import '../../../model/health_assessment/client_intake_form.dart';

bool isIntakeSelectionField(IntakeField field) {
  return switch (field) {
    IntakeField.gender ||
    IntakeField.diabetes ||
    IntakeField.diabetesType ||
    IntakeField.dietaryPreference ||
    IntakeField.dailyEnergyLevels ||
    IntakeField.dailyActivityLevel ||
    IntakeField.canCookDaily ||
    IntakeField.mealComplexity ||
    IntakeField.repeatMeals ||
    IntakeField.cookLunchDinner ||
    IntakeField.diabetesInsulinUse ||
    IntakeField.mealTypes => true,
    _ => false,
  };
}

class IntakeSelectionField extends StatelessWidget {
  const IntakeSelectionField({
    super.key,
    required this.field,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    required this.validator,
  });

  final IntakeField field;
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<IntakeField> onChanged;
  final String? Function() validator;

  static const _mealTypes = ['Breakfast', 'Lunch', 'Snack', 'Dinner'];

  @override
  Widget build(BuildContext context) {
    final options = _options(field);
    if (options == null) return const SizedBox.shrink();
    final multi = field == IntakeField.mealTypes;
    final selected = controller.text
        .split(',')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toSet();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          field.formLabel,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in options)
              FilterChip(
                label: Text(option),
                selected: multi
                    ? selected.contains(option)
                    : controller.text.trim() == option,
                onSelected: enabled
                    ? (select) {
                        if (multi) {
                          if (select) {
                            selected.add(option);
                          } else {
                            selected.remove(option);
                          }
                          final value = selected.isEmpty
                              ? ''
                              : selected.join(', ');
                          controller.text = value;
                        } else {
                          controller.text = select ? option : '';
                        }
                        onChanged(field);
                      }
                    : null,
              ),
          ],
        ),
        if (validator() case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }

  List<String>? _options(IntakeField field) {
    return switch (field) {
      IntakeField.gender => const ['Male', 'Female', 'Other'],
      IntakeField.diabetes => const ['Yes', 'No'],
      IntakeField.diabetesType => const [
        'Type 1',
        'Type 2',
        'Gestational',
        'Other',
      ],
      IntakeField.dietaryPreference => const ['Vegetarian', 'Non-vegetarian'],
      IntakeField.dailyEnergyLevels => const ['Low', 'Medium', 'High'],
      IntakeField.dailyActivityLevel => const ['Low', 'Medium', 'High'],
      IntakeField.canCookDaily => const ['Yes', 'No'],
      IntakeField.mealComplexity => const ['Simple', 'Elaborate'],
      IntakeField.repeatMeals => const ['Yes', 'No'],
      IntakeField.cookLunchDinner => const ['Yes', 'No'],
      IntakeField.diabetesInsulinUse => const ['Yes', 'No'],
      IntakeField.mealTypes => _mealTypes,
      _ => null,
    };
  }
}
