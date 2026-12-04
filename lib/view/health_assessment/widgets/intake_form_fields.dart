import 'package:flutter/material.dart';

import '../../../model/health_assessment/client_intake_form.dart';
import '../../onboarding/widgets/journey_step_heading.dart';
import 'training_preferences_fields.dart';
import 'intake_selection_fields.dart';

class IntakeFormFields extends StatelessWidget {
  const IntakeFormFields({
    super.key,
    required this.controllers,
    required this.step,
    required this.enabled,
    required this.onChanged,
    required this.validator,
    this.heightInput,
    this.fieldKeys,
  });

  final Map<IntakeField, TextEditingController> controllers;
  final IntakeStep step;
  final bool enabled;
  final ValueChanged<IntakeField> onChanged;
  final String? Function(IntakeField) validator;
  final IntakeHeightInput? heightInput;
  final Map<IntakeField, GlobalKey>? fieldKeys;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final field in visibleIntakeStepFields(step, controllers))
          Padding(
            key: fieldKeys?[field],
            padding: const EdgeInsets.only(bottom: 18),
            child: field == IntakeField.height && heightInput != null
                ? heightInput!
                : isIntakeSelectionField(field)
                    ? IntakeSelectionField(
                        field: field,
                        controller: controllers[field]!,
                        enabled: enabled,
                        onChanged: onChanged,
                      )
                    : _IntakeInput(
                        field: field,
                        controller: controllers[field]!,
                        enabled: enabled,
                        onChanged: () => onChanged(field),
                        validator: () => validator(field),
                      ),
          ),
        if (step == IntakeStep.training)
          TrainingPreferencesFields(
            controllers: controllers,
            enabled: enabled,
            onChanged: onChanged,
          ),
        if (step == IntakeStep.measurements)
          BmiPreviewCard(
            bmi: intakeBmi(
              controllers[IntakeField.height]!.text.trim(),
              controllers[IntakeField.weight]!.text.trim(),
            ),
          ),
      ],
    );
  }
}

const List<IntakeField> _diabetesSubFields = [
  IntakeField.diabetesType,
  IntakeField.diabetesOnsetYear,
  IntakeField.diabetesHbA1c,
  IntakeField.diabetesFbs,
  IntakeField.diabetesPbs,
  IntakeField.diabetesMonitoring,
  IntakeField.diabetesInsulinUse,
];

const List<IntakeField> _trainingPreferenceFields = [
  IntakeField.trainingLocation,
  IntakeField.gymName,
  IntakeField.trainingExperience,
  IntakeField.workoutDays,
  IntakeField.sessionDuration,
  IntakeField.workoutPlan,
];

List<IntakeField> visibleIntakeStepFields(
  IntakeStep step,
  Map<IntakeField, TextEditingController> controllers,
) {
  var fields = step == IntakeStep.training
      ? step.fields
          .where((field) => !_trainingPreferenceFields.contains(field))
          .toList()
      : step.fields;
  // Only render fields the host provided a controller for (for example,
  // the onboarding measurements step only collects height and weight).
  fields = fields.where((field) => controllers.containsKey(field)).toList();
  if (step != IntakeStep.health) return fields;
  final diabetes = controllers[IntakeField.diabetes]?.text.trim() ?? '';
  if (diabetes != 'Yes') {
    return fields.where((field) => !_diabetesSubFields.contains(field)).toList();
  }
  return fields;
}

class IntakeSectionHeading extends StatelessWidget {
  const IntakeSectionHeading({
    super.key,
    required this.step,
    this.showDescription = false,
  });

  final IntakeStep step;
  final bool showDescription;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, description) = switch (step) {
      IntakeStep.measurements => (
        Icons.straighten_rounded,
        'Add your height and weight to calculate your BMI.',
      ),
      IntakeStep.training => (
        Icons.fitness_center_rounded,
        'Set a fitness goal. Training preferences are optional.',
      ),
      IntakeStep.health => (
        Icons.medical_services_outlined,
        'Share anything your care team should account for.',
      ),
      IntakeStep.food => (
        Icons.restaurant_menu_rounded,
        'Share any allergies, dietary restrictions, and foods you enjoy.',
      ),
    };
    if (showDescription) {
      return JourneyStepHeading(
        icon: icon,
        title: step.label,
        description: description,
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _IntakeIcon(
          icon: icon,
          background: colors.primaryContainer,
          foreground: colors.onPrimaryContainer,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(step.label, style: theme.textTheme.titleMedium),
          ),
        ),
      ],
    );
  }
}

class BmiPreviewCard extends StatelessWidget {
  const BmiPreviewCard({super.key, required this.bmi});

  final double? bmi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IntakeIcon(
              icon: Icons.speed_rounded,
              background: colors.surface,
              foreground: colors.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BMI estimate',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  AnimatedSize(
                    alignment: AlignmentDirectional.topStart,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        bmi == null
                            ? 'Enter your height and weight to see your estimate.'
                            : '${bmi!.toStringAsFixed(1)} kg/m²',
                        style:
                            (bmi == null
                                    ? theme.textTheme.bodySmall
                                    : theme.textTheme.titleLarge)
                                ?.copyWith(color: colors.onSecondaryContainer),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IntakeIcon extends StatelessWidget {
  const _IntakeIcon({
    required this.icon,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Icon(icon, color: foreground, size: 20),
    ),
  );
}

class IntakeHeightInput extends StatelessWidget {
  const IntakeHeightInput({
    super.key,
    required this.centimeters,
    required this.feet,
    required this.inches,
    required this.useFeetAndInches,
    required this.enabled,
    required this.onUnitsChanged,
    required this.onCentimetersChanged,
    required this.onFeetAndInchesChanged,
    required this.validator,
  });

  final TextEditingController centimeters;
  final TextEditingController feet;
  final TextEditingController inches;
  final bool useFeetAndInches;
  final bool enabled;
  final ValueChanged<bool> onUnitsChanged;
  final VoidCallback onCentimetersChanged;
  final VoidCallback onFeetAndInchesChanged;
  final String? Function() validator;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          label: 'Height unit',
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('cm')),
              ButtonSegment(value: true, label: Text('ft and in')),
            ],
            selected: {useFeetAndInches},
            onSelectionChanged: enabled
                ? (selection) => onUnitsChanged(selection.single)
                : null,
          ),
        ),
      ),
      const SizedBox(height: 12),
      if (useFeetAndInches)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                key: const ValueKey('height_feet'),
                controller: feet,
                enabled: enabled,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                maxLength: 2,
                decoration: const InputDecoration(
                  labelText: 'Height (ft)',
                  hintText: 'e.g. 5',
                  counterText: '',
                  errorMaxLines: 3,
                ),
                onChanged: (_) => onFeetAndInchesChanged(),
                validator: (_) => validator(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                key: const ValueKey('height_inches'),
                controller: inches,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                maxLength: 5,
                decoration: const InputDecoration(
                  labelText: 'Inches',
                  hintText: 'e.g. 7',
                  counterText: '',
                ),
                onChanged: (_) => onFeetAndInchesChanged(),
              ),
            ),
          ],
        )
      else
        _IntakeInput(
          field: IntakeField.height,
          controller: centimeters,
          enabled: enabled,
          onChanged: onCentimetersChanged,
          validator: validator,
        ),
    ],
  );
}

class _IntakeInput extends StatefulWidget {
  const _IntakeInput({
    required this.field,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    required this.validator,
  });

  final IntakeField field;
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;
  final String? Function() validator;

  @override
  State<_IntakeInput> createState() => _IntakeInputState();
}

class _IntakeInputState extends State<_IntakeInput> {
  late final _focus = FocusNode()..addListener(_focusChanged);

  void _focusChanged() => setState(() {});

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final noneLabel = switch (field) {
      IntakeField.medicalHistory => 'No medical history',
      IntakeField.allergies => 'No allergies',
      IntakeField.restrictions => 'No restrictions',
      _ => null,
    };
    final noneSelected =
        noneLabel != null &&
        widget.controller.text.trim().toLowerCase() == 'none';
    final showInput = !noneSelected || _focus.hasFocus;
    final multiline = field.maxLength == 1000;
    final keyboard = switch (field) {
      _ when field.range != null => const TextInputType.numberWithOptions(
        decimal: true,
      ),
      _ => multiline ? TextInputType.multiline : TextInputType.text,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showInput)
          TextFormField(
            key: ValueKey(field.key),
            controller: widget.controller,
            focusNode: _focus,
            enabled: widget.enabled,
            keyboardType: keyboard,
            textInputAction: multiline
                ? TextInputAction.newline
                : TextInputAction.next,
            minLines: 1,
            maxLines: multiline ? 4 : 1,
            maxLength: field.maxLength,
            decoration: InputDecoration(
              labelText: field.label,
              prefixIcon: Icon(switch (field) {
                IntakeField.height => Icons.height_rounded,
                IntakeField.weight => Icons.monitor_weight_outlined,
                IntakeField.waist ||
                IntakeField.hip ||
                IntakeField.chest => Icons.straighten_rounded,
                IntakeField.goals => Icons.flag_outlined,
                IntakeField.medicalHistory =>
                  Icons.medical_information_outlined,
                IntakeField.allergies => Icons.warning_amber_rounded,
                IntakeField.restrictions => Icons.no_food_outlined,
                IntakeField.foodPreferences => Icons.restaurant_menu_rounded,
                _ => null,
              }),
              hintText: switch (field) {
                IntakeField.height => 'e.g. 170',
                IntakeField.weight => 'e.g. 65.5',
                IntakeField.waist ||
                IntakeField.hip ||
                IntakeField.chest => null,
                IntakeField.goals => 'e.g. Build stamina',
                IntakeField.medicalHistory => 'e.g. Asthma',
                IntakeField.allergies => 'e.g. Peanuts',
                IntakeField.restrictions => 'e.g. Vegetarian',
                IntakeField.foodPreferences => 'e.g. Dal bhat, fruit',
                _ => null,
              },
              counterText: '',
            ),
            onChanged: (_) => widget.onChanged(),
            validator: (_) => widget.validator(),
          ),
        if (noneLabel != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilterChip(
              label: Text(noneLabel),
              selected: noneSelected,
              onSelected: widget.enabled
                  ? (selected) {
                      _focus.unfocus();
                      widget.controller.text = selected ? 'None' : '';
                      widget.onChanged();
                    }
                  : null,
            ),
          ),
      ],
    );
  }
}
