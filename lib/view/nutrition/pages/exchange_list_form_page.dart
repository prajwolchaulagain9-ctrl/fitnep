import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/nutrition/exchange_list_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../widgets/diet_plan_portions.dart' show DietPlanReorderButton;
import '../widgets/food_catalogue_picker.dart';
import 'exchange_list_details_page.dart';

/// Creates an exchange list, or edits an active one: name, description, an
/// optional food group and 2–30 alternatives the dietitian chooses, each with
/// its own portion. No nutrition is shown or compared.
class ExchangeListFormPage extends ConsumerStatefulWidget {
  const ExchangeListFormPage({this.list, super.key});

  /// The list to edit; null creates a new list.
  final ExchangeList? list;

  @override
  ConsumerState<ExchangeListFormPage> createState() =>
      _ExchangeListFormPageState();
}

class _ExchangeListFormPageState extends ConsumerState<ExchangeListFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.list?.name);
  late final _description = TextEditingController(
    text: widget.list?.description,
  );
  late ExchangeFoodGroup? _group = widget.list?.foodGroup;
  late final List<DietPlanFood> _foods = [
    for (final alternative in widget.list?.alternatives ?? const [])
      alternative.food,
  ];
  // One ID per new list, so a retried save never creates a second list.
  late final String _requestId = newPackageRequestId();
  bool _saving = false;
  String? _error;

  bool get _editing => widget.list != null;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<DietPlanFood?> _pickFood({DietPlanFood? replacing}) =>
      showDialog<DietPlanFood>(
        context: context,
        builder: (_) => FoodCataloguePicker(
          savedFoods: {for (final food in _foods) food.foodId: food},
          replacing: replacing,
          allowScheduling: false,
          // F2: exchange lists never show nutrition.
          hideNutrition: true,
        ),
      );

  Future<void> _editFood([int? index]) async {
    final food = index == null
        ? await _pickFood()
        : await showFoodAmountDialog(
            context,
            _foods[index],
            allowScheduling: false,
            pickReplacement: (_) => _pickFood(replacing: _foods[index]),
          );
    if (food == null || !mounted) return;
    final duplicate = _foods.indexed.any(
      (entry) => entry.$2.foodId == food.foodId && entry.$1 != index,
    );
    setState(() {
      if (duplicate) {
        _error = 'This food is already in the list.';
        return;
      }
      _error = null;
      if (index == null) {
        _foods.add(food);
      } else {
        _foods[index] = food;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final valid = _formKey.currentState!.validate();
    String? problem;
    if (_foods.length < ExchangeList.minAlternatives) {
      problem = 'Add at least ${ExchangeList.minAlternatives} alternatives.';
    } else if (_foods.any(
      (food) => (food.amount ?? 0) > ExchangeList.maxAmount,
    )) {
      problem = 'Enter an amount of up to 10,000 for each food.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (!valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final draft = ExchangeListDraft(
      name: _name.text,
      description: _description.text,
      foodGroup: _group,
      foods: List.unmodifiable(_foods),
    );
    final repository = ref.read(exchangeListRepositoryProvider);
    try {
      final saved = _editing
          ? await repository.update(widget.list!, draft)
          : await repository.create(draft, requestId: _requestId);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyErrorMessage(error, action: 'save this list'),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = !_saving;
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Edit exchange list' : 'New exchange list'),
        leading: IconButton(
          tooltip: 'Close',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          // Not a lazy list: every field must stay built so the form
          // validates fields that are scrolled off screen.
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Save food alternatives only. Do not include client names, '
                  'contact details or health information.',
                  key: const Key('exchange_list_privacy_hint'),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('exchange_list_name'),
                  controller: _name,
                  enabled: enabled,
                  maxLength: ExchangeList.maxNameLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'List name',
                    hintText: 'e.g. Breakfast cereals',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a list name.'
                      : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('exchange_list_description_field'),
                  controller: _description,
                  enabled: enabled,
                  maxLength: ExchangeList.maxDescriptionLength,
                  minLines: 2,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    hintText: 'When to use these alternatives',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a description.'
                      : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<ExchangeFoodGroup?>(
                  key: const Key('exchange_list_group'),
                  initialValue: _group,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Food group (optional)',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('No group'),
                    ),
                    for (final group in ExchangeFoodGroup.values)
                      DropdownMenuItem(value: group, child: Text(group.label)),
                  ],
                  onChanged: enabled
                      ? (group) => setState(() => _group = group)
                      : null,
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(
                    'Alternatives',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(height: 4),
                Text(exchangeListDisclaimer, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                if (_foods.isEmpty)
                  Text(
                    'No alternatives yet. Add at least two foods with their '
                    'portions.',
                    style: theme.textTheme.bodyMedium,
                  ),
                for (final (index, food) in _foods.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ExchangeFoodRow(
                      key: Key('exchange_list_form_food_${food.foodId}'),
                      food: food,
                      onTap: enabled ? () => _editFood(index) : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DietPlanReorderButton(
                            tooltip: 'Move ${food.name} up',
                            icon: Icons.keyboard_arrow_up,
                            onPressed: enabled && index > 0
                                ? () => setState(
                                    () => _foods.insert(
                                      index - 1,
                                      _foods.removeAt(index),
                                    ),
                                  )
                                : null,
                          ),
                          DietPlanReorderButton(
                            tooltip: 'Move ${food.name} down',
                            icon: Icons.keyboard_arrow_down,
                            onPressed: enabled && index + 1 < _foods.length
                                ? () => setState(
                                    () => _foods.insert(
                                      index + 1,
                                      _foods.removeAt(index),
                                    ),
                                  )
                                : null,
                          ),
                          IconButton(
                            tooltip: 'Remove ${food.name}',
                            onPressed: enabled
                                ? () => setState(() => _foods.removeAt(index))
                                : null,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('exchange_list_add_food'),
                    onPressed:
                        enabled && _foods.length < ExchangeList.maxAlternatives
                        ? () => _editFood()
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Add alternative'),
                  ),
                ),
                if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      key: const Key('exchange_list_form_error'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('exchange_list_save'),
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: Text(_saving ? 'Saving…' : 'Save list'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
