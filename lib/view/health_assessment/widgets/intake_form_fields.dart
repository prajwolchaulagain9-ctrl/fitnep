import 'package:flutter/material.dart';

import '../../../model/health_assessment/client_intake_form.dart';
import '../../onboarding/widgets/journey_step_heading.dart';
import 'training_preferences_fields.dart';
import 'intake_selection_fields.dart';
import 'country_field.dart';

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
    this.age,
    this.packageName,
  });

  final Map<IntakeField, TextEditingController> controllers;
  final IntakeStep step;
  final bool enabled;
  final ValueChanged<IntakeField> onChanged;
  final String? Function(IntakeField) validator;
  final IntakeHeightInput? heightInput;
  final Map<IntakeField, GlobalKey>? fieldKeys;
  final int? age;

  /// The client's selected program name, when it is known. The intake answer
  /// still carries the text; only the presentation is read-only.
  final String? packageName;

  @override
  Widget build(BuildContext context) {
    final fields = visibleIntakeStepFields(step, controllers);
    final children = <Widget>[];
    if (step == IntakeStep.measurements) {
      const groups = [
        (
          'Personal details',
          [
            IntakeField.fullName,
            IntakeField.contactPhone,
            IntakeField.contactEmail,
            IntakeField.gender,
          ],
        ),
        (
          'Measurements',
          [IntakeField.height, IntakeField.weight, IntakeField.targetWeight],
        ),
        (
          'Location and program',
          [
            IntakeField.currentCountry,
            IntakeField.emergencyContactPhone,
            IntakeField.packageChoice,
          ],
        ),
      ];
      for (final (title, groupFields) in groups) {
        final visible = groupFields.where(fields.contains).toList();
        if (visible.isEmpty) continue;
        children.add(_GroupHeading(title));
        for (final field in visible) {
          if (field == IntakeField.targetWeight &&
              visible.contains(IntakeField.weight) &&
              fields.contains(IntakeField.weight)) {
            continue;
          }
          if (field == IntakeField.weight &&
              visible.contains(IntakeField.targetWeight) &&
              fields.contains(IntakeField.targetWeight)) {
            children.add(
              LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context);
                  final weight = _paddedField(field);
                  final target = _paddedField(IntakeField.targetWeight);
                  if (constraints.maxWidth < scale.scale(460)) {
                    return Column(children: [weight, target]);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: weight),
                      const SizedBox(width: 12),
                      Expanded(child: target),
                    ],
                  );
                },
              ),
            );
            continue;
          }
          children.add(_paddedField(field));
        }
      }
    } else {
      for (final field in fields) {
        children.add(_paddedField(field));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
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
            age: age,
          ),
      ],
    );
  }

  Widget _paddedField(IntakeField field) => Padding(
    key: fieldKeys?[field],
    padding: const EdgeInsets.only(bottom: 12),
    child: _fieldBody(field),
  );

  Widget _fieldBody(IntakeField field) {
    if (field == IntakeField.height && heightInput != null) return heightInput!;
    if (field == IntakeField.currentCountry) {
      return IntakeCountryField(
        controller: controllers[field]!,
        enabled: enabled,
        onChanged: () => onChanged(field),
        validator: () => validator(field),
      );
    }
    if (field == IntakeField.packageChoice &&
        packageName == controllers[field]!.text.trim()) {
      return _IntakeInput(
        field: field,
        controller: controllers[field]!,
        enabled: enabled,
        readOnly: true,
        helperText: 'Your selected program',
        onChanged: () => onChanged(field),
        validator: () => validator(field),
      );
    }
    if (isIntakeSelectionField(field)) {
      return IntakeSelectionField(
        field: field,
        controller: controllers[field]!,
        enabled: enabled,
        onChanged: onChanged,
        validator: () => validator(field),
      );
    }
    return _IntakeInput(
      field: field,
      controller: controllers[field]!,
      enabled: enabled,
      onChanged: () => onChanged(field),
      validator: () => validator(field),
      helperText: switch (field) {
        IntakeField.contactEmail =>
          'Optional. Add a different contact address if preferred.',
        IntakeField.medications => 'Include supplements and doses, if known.',
        _ => null,
      },
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 10),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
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
    return fields
        .where((field) => !_diabetesSubFields.contains(field))
        .toList();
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
  const BmiPreviewCard({super.key, required this.bmi, this.age});

  final double? bmi;

  /// Adult BMI categories are used from age 20.
  final int? age;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final assessment = bmi == null ? null : bmiAssessmentFor(bmi!, age: age);
    final categoryColor = switch (assessment?.category) {
      BmiCategory.underweight => colors.tertiary,
      BmiCategory.overweight || BmiCategory.obesity => colors.error,
      BmiCategory.normalWeight => colors.primary,
      null => colors.onSurfaceVariant,
    };
    return Card(
      margin: const EdgeInsets.only(top: 2, bottom: 12),
      color: colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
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
                            assessment == null
                                ? 'Enter your height and weight to see your estimate.'
                                : assessment.valueLabel,
                            style:
                                (assessment == null
                                        ? theme.textTheme.bodySmall
                                        : theme.textTheme.headlineSmall)
                                    ?.copyWith(
                                      color: colors.onSecondaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (assessment?.category != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: categoryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: categoryColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      assessment!.headline,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: categoryColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            if (assessment != null) ...[
              const SizedBox(height: 10),
              Text(
                assessment.explanation,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSecondaryContainer,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                assessment.adultCategories
                    ? 'Adult BMI categories are a general screening guide, not a medical diagnosis.'
                    : 'BMI is a general screening guide, not a medical diagnosis.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSecondaryContainer.withValues(alpha: 0.8),
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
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
        LayoutBuilder(
          builder: (context, constraints) {
            final feetField = TextFormField(
              key: const ValueKey('height_feet'),
              controller: feet,
              enabled: enabled,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              maxLength: 2,
              decoration: const InputDecoration(
                labelText: 'Height (ft) *',
                hintText: 'e.g. 5',
                counterText: '',
                errorMaxLines: 3,
              ),
              onChanged: (_) => onFeetAndInchesChanged(),
              validator: (_) => validator(),
            );
            final inchesField = TextFormField(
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
            );
            if (constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(240)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [feetField, inchesField],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: feetField),
                const SizedBox(width: 12),
                Expanded(child: inchesField),
              ],
            );
          },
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
    this.readOnly = false,
    this.helperText,
  });

  final IntakeField field;
  final TextEditingController controller;
  final bool enabled;
  final bool readOnly;
  final String? helperText;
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
      IntakeField.medications => 'No medications or supplements',
      IntakeField.allergies => 'No allergies',
      IntakeField.restrictions => 'No restrictions',
      _ => null,
    };
    final noneSelected =
        noneLabel != null &&
        widget.controller.text.trim().toLowerCase() == 'none';
    final showInput = !noneSelected || _focus.hasFocus;
    final labelAbove =
        MediaQuery.sizeOf(context).width <= 420 &&
        MediaQuery.textScalerOf(context).scale(16) >= 24;
    final multiline = field.maxLength >= 1000;
    final keyboard = switch (field) {
      IntakeField.contactEmail => TextInputType.emailAddress,
      IntakeField.contactPhone ||
      IntakeField.emergencyContactPhone => TextInputType.phone,
      _ when field.range != null => const TextInputType.numberWithOptions(
        decimal: true,
      ),
      _ => multiline ? TextInputType.multiline : TextInputType.text,
    };
    final icon = switch (field) {
      IntakeField.fullName => Icons.person_outline,
      IntakeField.contactPhone => Icons.phone_outlined,
      IntakeField.contactEmail => Icons.mail_outline,
      IntakeField.height => Icons.height_rounded,
      IntakeField.weight => Icons.monitor_weight_outlined,
      IntakeField.targetWeight => Icons.flag_outlined,
      IntakeField.waist ||
      IntakeField.hip ||
      IntakeField.chest => Icons.straighten_rounded,
      IntakeField.goals => Icons.flag_outlined,
      IntakeField.medicalHistory => Icons.medical_information_outlined,
      IntakeField.medications => Icons.medication_outlined,
      IntakeField.allergies => Icons.warning_amber_rounded,
      IntakeField.restrictions => Icons.no_food_outlined,
      IntakeField.foodPreferences => Icons.restaurant_menu_rounded,
      IntakeField.currentCountry => Icons.public_rounded,
      IntakeField.packageChoice => Icons.inventory_2_outlined,
      IntakeField.emergencyContactPhone => Icons.emergency_outlined,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (labelAbove || !showInput)
          ExcludeSemantics(
            excluding: showInput,
            child: Padding(
              padding: EdgeInsets.only(bottom: showInput ? 8 : 0),
              child: Text(
                field.formLabel,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ),
        if (showInput)
          Semantics(
            label: labelAbove ? field.formLabel : null,
            child: TextFormField(
              key: ValueKey(field.key),
              controller: widget.controller,
              focusNode: _focus,
              enabled: widget.enabled,
              readOnly: widget.readOnly,
              keyboardType: keyboard,
              textInputAction: multiline
                  ? TextInputAction.newline
                  : TextInputAction.next,
              minLines: 1,
              maxLines: multiline ? 4 : 1,
              maxLength: field.maxLength,
              decoration: InputDecoration(
                labelText: labelAbove ? null : field.formLabel,
                errorMaxLines: 3,
                prefixIcon: icon == null ? null : Icon(icon),
                helperText: widget.helperText,
                helperMaxLines: 4,
                hintText: switch (field) {
                  IntakeField.height => 'e.g. 170',
                  IntakeField.weight => 'e.g. 65.5',
                  IntakeField.targetWeight => 'e.g. 60',
                  IntakeField.contactEmail => 'you@example.com',
                  IntakeField.contactPhone ||
                  IntakeField.emergencyContactPhone => 'e.g. +977 9800000000',
                  IntakeField.waist ||
                  IntakeField.hip ||
                  IntakeField.chest => null,
                  IntakeField.goals => 'e.g. Build stamina',
                  IntakeField.medicalHistory => 'e.g. Asthma',
                  IntakeField.medications => 'e.g. Vitamin D, 1,000 IU daily',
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
