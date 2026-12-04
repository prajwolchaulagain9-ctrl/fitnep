import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../routes/route_access_gate.dart';
import 'diet_plan_days_editor.dart';
import 'diet_plan_portions.dart';
import 'food_catalogue_picker.dart';
import 'nutrition_form_dialog.dart';

class DietPlanEditor extends ConsumerStatefulWidget {
  const DietPlanEditor({required this.plan, required this.onSave, super.key});

  final Map<String, dynamic>? plan;
  final Future<String?> Function(Map<String, dynamic>) onSave;

  @override
  ConsumerState<DietPlanEditor> createState() => _DietPlanEditorState();
}

class _DietPlanEditorState extends ConsumerState<DietPlanEditor> {
  final _formKey = GlobalKey<FormState>();
  final _daysKey = GlobalKey<DietPlanDaysEditorState>();
  late final _title = TextEditingController(
    text: widget.plan?['title'] as String?,
  );
  late final _description = TextEditingController(
    text: widget.plan?['description'] as String?,
  );
  late final _foods = DietPlanFood.readList(widget.plan?['food_items']);

  /// A plan keeps the meal layout it was created with. New plans start
  /// day-wise; the flat list stays available for legacy-style plans.
  late bool _dayWise =
      widget.plan == null ||
      (widget.plan!['days'] is List &&
          (widget.plan!['days'] as List).isNotEmpty);

  bool _saving = false;
  String? _saveError;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _addFood() async {
    final food = await showDialog<DietPlanFood>(
      context: context,
      builder: (_) => const FoodCataloguePicker(),
    );
    if (food != null && mounted) setState(() => _foods.add(food));
  }

  Future<void> _changeAmount(int index) async {
    final food = await showFoodAmountDialog(context, _foods[index]);
    if (food != null && mounted) setState(() => _foods[index] = food);
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final days = _dayWise ? _daysKey.currentState?.days : null;
    final error = await widget.onSave({
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      if (_dayWise)
        'days': (days ?? const <DietPlanDay>[])
            .map((day) => day.toJson())
            .toList()
      else if (_foods.isNotEmpty || widget.plan?['food_items'] != null)
        'food_items': _foods.map((food) => food.toSelection()).toList(),
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveError = error;
    });
    if (error == null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthorizationService(ref.watch(routeSessionProvider).value?.role)
        .hasPermission('manage_diet_plans')) {
      return const AlertDialog(
        title: Text('Access denied'),
        content: Text('You do not have permission to access this feature.'),
      );
    }
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_saving,
      child: NutritionFormDialog(
        title: widget.plan == null ? 'Create diet plan' : 'Edit diet plan',
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              TextFormField(
                controller: _title,
                enabled: !_saving,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Plan title'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a plan title.'
                    : null,
              ),
              TextFormField(
                controller: _description,
                enabled: !_saving,
                maxLength: 10000,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Diet plan'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the diet plan.'
                    : null,
              ),
              if (widget.plan == null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (label, dayWise) in const [
                      ('Day-wise meals', true),
                      ('Flat food list', false),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _dayWise == dayWise,
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _dayWise = dayWise),
                      ),
                  ],
                ),
              if (_dayWise)
                DietPlanDaysEditor(
                  key: _daysKey,
                  initialDays: DietPlanDay.readList(widget.plan?['days']),
                  enabled: !_saving,
                )
              else ...[
                if (_foods.isNotEmpty)
                  DietPlanPortions(
                    foods: _foods,
                    enabled: !_saving,
                    onEdit: _changeAmount,
                    onRemove: (index) => setState(() => _foods.removeAt(index)),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _addFood,
                    icon: const Icon(Icons.add),
                    label: const Text('Add food'),
                  ),
                ),
              ],
              if (_saveError case final String error)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? 'Saving…' : 'Save plan'),
          ),
        ],
      ),
    );
  }
}
