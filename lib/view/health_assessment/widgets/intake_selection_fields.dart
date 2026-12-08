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
  });

  final IntakeField field;
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<IntakeField> onChanged;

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
          _label(field),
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
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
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

  String _label(IntakeField field) {
    return switch (field) {
      IntakeField.gender => 'Gender',
      IntakeField.diabetes => 'Diabetes',
      IntakeField.diabetesType => 'Diabetes type',
      IntakeField.dietaryPreference => 'Food preference',
      IntakeField.dailyEnergyLevels => 'Daily energy levels',
      IntakeField.dailyActivityLevel => 'Daily physical activity level',
      IntakeField.canCookDaily => 'Ability to cook daily',
      IntakeField.mealComplexity => 'Preference for simple or elaborate meals',
      IntakeField.repeatMeals => 'Willingness to repeat meals',
      IntakeField.cookLunchDinner =>
        'Ability to cook different meals for lunch and dinner',
      IntakeField.diabetesInsulinUse => 'Insulin use',
      IntakeField.mealTypes => 'Preferred meal types',
      _ => field.label,
    };
  }
}
