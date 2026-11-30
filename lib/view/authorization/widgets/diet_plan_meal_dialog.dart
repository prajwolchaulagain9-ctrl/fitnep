import 'package:flutter/material.dart';

import '../../../model/authorization/diet_plan.dart';
import 'diet_plan_meals.dart';

class DietPlanMealDialog extends StatefulWidget {
  const DietPlanMealDialog({this.meal, super.key});

  final DietPlanMeal? meal;

  @override
  State<DietPlanMealDialog> createState() => _DietPlanMealDialogState();
}

class _DietPlanMealDialogState extends State<DietPlanMealDialog> {
  final _form = GlobalKey<FormState>();
  late DietMealType _type = widget.meal?.type ?? DietMealType.breakfast;
  late String _notes = widget.meal?.notes ?? '';
  late final _foods =
      widget.meal?.foods
          .map((food) => _FoodInput(name: food.name, portion: food.portion))
          .toList() ??
      [_FoodInput()];
  TimeOfDay? _time;

  void _save() {
    if (!_form.currentState!.validate()) return;
    _form.currentState!.save();
    final time = _time!;
    Navigator.of(context).pop(
      DietPlanMeal(
        type: _type,
        time:
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
        foods: [
          for (final food in _foods)
            DietPlanFood(name: food.name.trim(), portion: food.portion.trim()),
        ],
        notes: _notes.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
                            field.value ?? const TimeOfDay(hour: 8, minute: 0),
                      );
                      if (time != null && field.mounted) field.didChange(time);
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
              Padding(
                key: ObjectKey(food),
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Food ${index + 1}',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (_foods.length > 1)
                          IconButton(
                            tooltip: 'Remove food ${index + 1}',
                            onPressed: () =>
                                setState(() => _foods.removeAt(index)),
                            icon: const Icon(Icons.close),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: food.name,
                      decoration: const InputDecoration(
                        labelText: 'Food name',
                        counterText: '',
                      ),
                      maxLength: 120,
                      textInputAction: TextInputAction.next,
                      onChanged: (value) => food.name = value,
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
                      onChanged: (value) => food.portion = value,
                      validator: (value) =>
                          value!.trim().isEmpty ? 'Enter a portion.' : null,
                    ),
                  ],
                ),
              ),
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

class _FoodInput {
  _FoodInput({this.name = '', this.portion = ''});

  String name;
  String portion;
}
