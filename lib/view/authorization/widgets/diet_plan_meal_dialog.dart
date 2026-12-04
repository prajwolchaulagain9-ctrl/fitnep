import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_conflicts.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import 'diet_plan_meals.dart';

class DietPlanMealDialog extends ConsumerStatefulWidget {
  const DietPlanMealDialog({required this.intakeAccess, this.meal, super.key});

  final ({String clientId, String viewerId}) intakeAccess;
  final DietPlanMeal? meal;

  @override
  ConsumerState<DietPlanMealDialog> createState() => _DietPlanMealDialogState();
}

class _DietPlanMealDialogState extends ConsumerState<DietPlanMealDialog> {
  final _form = GlobalKey<FormState>();
  late DietMealType _type = widget.meal?.type ?? DietMealType.breakfast;
  late String _notes = widget.meal?.notes ?? '';
  late final _foods =
      widget.meal?.foods.map(_FoodInput.new).toList() ?? [_FoodInput()];
  TimeOfDay? _time;

  void _save() {
    if (!_form.currentState!.validate() || _foods.isEmpty) return;
    _form.currentState!.save();
    final time = _time!;
    Navigator.of(context).pop(
      DietPlanMeal(
        type: _type,
        time:
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
        foods: [for (final food in _foods) food.value],
        notes: _notes.trim(),
      ),
    );
  }

  void _changeFood(_FoodInput food, VoidCallback update) {
    setState(() {
      update();
      food.reasons.clear();
      food.revision++;
    });
  }

  Widget _buildFood(
    BuildContext context,
    int index,
    _FoodInput food,
    Map<String, String> warnings,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      key: ObjectKey(food),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Food ${index + 1}', style: theme.textTheme.titleSmall),
              IconButton(
                tooltip: 'Remove food ${index + 1}',
                onPressed: () => setState(() => _foods.removeAt(index)),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          TextFormField(
            initialValue: food.name,
            decoration: const InputDecoration(
              labelText: 'Food name',
              counterText: '',
            ),
            maxLength: 120,
            textInputAction: TextInputAction.next,
            onChanged: (value) => _changeFood(food, () => food.name = value),
            validator: (value) =>
                value!.trim().isEmpty ? 'Enter a food name.' : null,
          ),
          const SizedBox(height: 8),
          TextFormField(
            initialValue: food.portion,
            decoration: const InputDecoration(
              labelText: 'Portion',
              hintText: 'e.g. 1 cup or 150 g',
              counterText: '',
            ),
            maxLength: 80,
            textInputAction: TextInputAction.next,
            onChanged: (value) => _changeFood(food, () => food.portion = value),
            validator: (value) =>
                value!.trim().isEmpty ? 'Enter a portion.' : null,
          ),
          const SizedBox(height: 8),
          TextFormField(
            initialValue: food.tagsText,
            decoration: const InputDecoration(
              labelText: 'Ingredient and allergen tags',
              hintText: 'e.g. peanuts, milk',
              helperText: 'Separate tags with commas.',
            ),
            textInputAction: TextInputAction.next,
            onChanged: (value) =>
                _changeFood(food, () => food.tagsText = value),
            validator: (_) =>
                food.tags.length > 12 || food.tags.any((tag) => tag.length > 64)
                ? 'Use up to 12 tags of 64 characters each.'
                : null,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<DietFoodCompatibility>(
            initialValue: food.dietaryTag,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Dietary compatibility',
            ),
            hint: const Text('Unspecified'),
            items: [
              const DropdownMenuItem(child: Text('Unspecified')),
              for (final tag in DietFoodCompatibility.values)
                DropdownMenuItem(value: tag, child: Text(tag.label)),
            ],
            onChanged: (value) =>
                _changeFood(food, () => food.dietaryTag = value),
          ),
          for (final warning in warnings.entries)
            Card.filled(
              margin: const EdgeInsets.only(top: 8),
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: colors.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              warning.value,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colors.onErrorContainer,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      key: ValueKey((warning.key, food.revision)),
                      initialValue: food.reasons[warning.key],
                      decoration: const InputDecoration(
                        labelText: 'Acknowledgement reason',
                        helperText:
                            'Remove this food or write a reason to keep it.',
                        helperMaxLines: 2,
                        counterText: '',
                      ),
                      maxLines: 2,
                      maxLength: 500,
                      onChanged: (value) => food.reasons[warning.key] = value,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final intake = ref.watch(clientIntakeProvider(widget.intakeAccess));
    final checks = DietPlanChecks(intake.asData?.value);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.meal == null ? 'Add meal' : 'Edit meal'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<DietMealType>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Meal type'),
                items: [
                  for (final type in DietMealType.values)
                    DropdownMenuItem(value: type, child: Text(type.label)),
                ],
                onChanged: (value) => _type = value!,
              ),
              const SizedBox(height: 12),
              FormField<TimeOfDay>(
                initialValue: widget.meal == null
                    ? null
                    : dietMealTime(widget.meal!.time),
                validator: (value) => value == null ? 'Set a meal time.' : null,
                onSaved: (value) => _time = value,
                builder: (field) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final time = await showTimePicker(
                          context: context,
                          initialTime:
                              field.value ??
                              const TimeOfDay(hour: 8, minute: 0),
                        );
                        if (time != null && field.mounted) {
                          field.didChange(time);
                        }
                      },
                      icon: const Icon(Icons.schedule_outlined),
                      label: Text(
                        field.value?.format(context) ?? 'Set meal time',
                      ),
                    ),
                    if (field.errorText case final error?)
                      Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (final (index, food) in _foods.indexed)
                _buildFood(context, index, food, checks(food.value)),
              if (_foods.isEmpty) const Text('Add at least one food.'),
              TextButton.icon(
                onPressed: _foods.length >= DietPlanMeal.maxFoods
                    ? null
                    : () => setState(() => _foods.add(_FoodInput())),
                icon: const Icon(Icons.add),
                label: const Text('Add food'),
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: _notes,
                decoration: const InputDecoration(
                  labelText: 'Special notes (optional)',
                  counterText: '',
                ),
                minLines: 2,
                maxLines: 3,
                maxLength: 500,
                onChanged: (value) => _notes = value,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save meal')),
      ],
    );
  }
}

class _FoodInput {
  _FoodInput([DietPlanFood? food])
    : name = food?.name ?? '',
      portion = food?.portion ?? '',
      tagsText = food?.allergenTags.join(', ') ?? '',
      dietaryTag = food?.dietaryTag,
      reasons = {...?food?.acknowledgements};

  String name;
  String portion;
  String tagsText;
  DietFoodCompatibility? dietaryTag;
  final Map<String, String> reasons;
  int revision = 0;

  List<String> get tags => tagsText
      .split(RegExp(r'[,;\n]'))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toSet()
      .toList();

  DietPlanFood get value => DietPlanFood(
    name: name.trim(),
    portion: portion.trim(),
    allergenTags: tags,
    dietaryTag: dietaryTag,
    acknowledgements: {
      for (final entry in reasons.entries)
        if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
    },
  );
}
