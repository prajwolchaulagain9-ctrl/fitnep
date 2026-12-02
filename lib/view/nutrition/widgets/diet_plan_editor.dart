import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../routes/route_access_gate.dart';
import 'food_catalogue_picker.dart';

class DietPlanEditor extends ConsumerStatefulWidget {
  const DietPlanEditor({required this.plan, required this.onSave, super.key});

  final Map<String, dynamic>? plan;
  final Future<String?> Function(Map<String, dynamic>) onSave;

  @override
  ConsumerState<DietPlanEditor> createState() => _DietPlanEditorState();
}

class _DietPlanEditorState extends ConsumerState<DietPlanEditor> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.plan?['title'] as String?,
  );
  late final _description = TextEditingController(
    text: widget.plan?['description'] as String?,
  );
  late final _foods = DietPlanFood.readList(widget.plan?['food_items']);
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
    final error = await widget.onSave({
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      if (_foods.isNotEmpty || widget.plan?['food_items'] != null)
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
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        scrollable: true,
        title: Text(
          widget.plan == null ? 'Create diet plan' : 'Edit diet plan',
        ),
        content: SizedBox(
          width: 420,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                const SizedBox(height: 12),
                for (final (index, food) in _foods.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.edit_outlined,
                      semanticLabel: 'Edit amount',
                    ),
                    title: Text(food.name),
                    subtitle: Text(
                      food.isCustom
                          ? '${food.portionLabel} · Custom'
                          : food.portionLabel,
                    ),
                    onTap: _saving ? null : () => _changeAmount(index),
                    trailing: IconButton(
                      tooltip: 'Remove ${food.name}',
                      onPressed: _saving
                          ? null
                          : () => setState(() => _foods.removeAt(index)),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _addFood,
                    icon: const Icon(Icons.add),
                    label: const Text('Add food'),
                  ),
                ),
                if (_saveError case final String error)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ),
              ],
            ),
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
