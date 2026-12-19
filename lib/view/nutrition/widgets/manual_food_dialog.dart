import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import 'nutrition_form_dialog.dart';

/// How the dietitian adds a food to a meal.
enum AddFoodSource { catalogue, manual }

/// Asks whether to choose a catalogue food or type one in.
Future<AddFoodSource?> chooseAddFoodSource(
  BuildContext context, {
  required String mealLabel,
}) => showModalBottomSheet<AddFoodSource>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      key: const Key('plan_add_food_sheet'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Add food to $mealLabel',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ListTile(
            key: const Key('plan_add_food_catalogue'),
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('Choose from Food Catalogue'),
            subtitle: const Text('Nutrition is calculated from the catalogue.'),
            onTap: () => Navigator.of(context).pop(AddFoodSource.catalogue),
          ),
          ListTile(
            key: const Key('plan_add_food_manual'),
            leading: const Icon(Icons.edit_note_outlined),
            title: const Text('Add Food Manually'),
            subtitle: const Text(
              'Type the food yourself. Nutrition is optional and is not '
              'calculated.',
            ),
            onTap: () => Navigator.of(context).pop(AddFoodSource.manual),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);

/// Adds or edits a manually typed food. Returns the food, or null when
/// cancelled. Editing keeps the food's ID so the plan stores one food.
Future<DietPlanFood?> showManualFoodDialog(
  BuildContext context, {
  DietPlanFood? food,
}) => showDialog<DietPlanFood>(
  context: context,
  builder: (_) => ManualFoodDialog(food: food),
);

class ManualFoodDialog extends StatefulWidget {
  const ManualFoodDialog({this.food, super.key});

  final DietPlanFood? food;

  @override
  State<ManualFoodDialog> createState() => _ManualFoodDialogState();
}

class _ManualFoodDialogState extends State<ManualFoodDialog> {
  static final _controlCharacters = RegExp(r'[\x00-\x1F\x7F]');
  final _form = GlobalKey<FormState>();
  late final DietPlanFood? _food = widget.food;
  late final _name = TextEditingController(text: _food?.name ?? '');
  late final _unit = TextEditingController(text: _food?.unit ?? '');
  late final _amount = TextEditingController(
    text: _food?.amount == null ? '' : formatFoodNumber(_food!.amount!),
  );
  late final _quantity = TextEditingController(text: _food?.amountText ?? '');
  late final _preparation = TextEditingController(
    text: _food?.preparation ?? '',
  );
  late final _tags = TextEditingController(
    text: _food?.allergenTags.join(', ') ?? '',
  );
  late final _calories = _numberController(
    _food?.enteredNutrition?.caloriesKcal,
  );
  late final _protein = _numberController(
    _food?.enteredNutrition?.proteinGrams,
  );
  late final _carbs = _numberController(
    _food?.enteredNutrition?.carbohydrateGrams,
  );
  late final _fat = _numberController(_food?.enteredNutrition?.fatGrams);
  late bool _textMode = _food?.amountText != null;
  late bool _showNutrition = _food?.enteredNutrition != null;

  static TextEditingController _numberController(double? value) =>
      TextEditingController(text: value == null ? '' : formatFoodNumber(value));

  @override
  void dispose() {
    for (final controller in [
      _name,
      _unit,
      _amount,
      _quantity,
      _preparation,
      _tags,
      _calories,
      _protein,
      _carbs,
      _fat,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _text(String? value, String label, int max, {bool required = true}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? 'Enter $label.' : null;
    if (text.length > max) return 'Use up to $max characters.';
    if (_controlCharacters.hasMatch(text)) {
      return 'Remove line breaks or control characters.';
    }
    return null;
  }

  List<String> _tagList() {
    final tags = <String>[];
    for (final part in _tags.text.split(',')) {
      final tag = part.trim();
      if (tag.isEmpty) continue;
      if (!tags.any(
        (existing) => existing.toLowerCase() == tag.toLowerCase(),
      )) {
        tags.add(tag);
      }
    }
    return tags;
  }

  String? _validateTags(String? _) {
    final tags = _tagList();
    if (tags.length > DietPlanFood.maxAllergenTags) {
      return 'Enter up to ${DietPlanFood.maxAllergenTags} tags.';
    }
    for (final tag in tags) {
      if (tag.length > DietPlanFood.maxAllergenTagLength) {
        return 'Each tag can have up to '
            '${DietPlanFood.maxAllergenTagLength} characters.';
      }
      if (_controlCharacters.hasMatch(tag)) {
        return 'Remove control characters.';
      }
    }
    return null;
  }

  String? Function(String?) _nutrient(double max) => (value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final number = double.tryParse(text);
    if (number == null || !number.isFinite || number < 0 || number > max) {
      return 'Enter 0 to ${formatFoodNumber(max)}.';
    }
    return null;
  };

  double? _number(TextEditingController controller) =>
      double.tryParse(controller.text.trim());

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final preparation = _preparation.text.trim();
    Navigator.of(context).pop(
      DietPlanFood.manual(
        foodId: _food?.foodId,
        name: _name.text.trim(),
        unit: _unit.text.trim(),
        amount: _textMode ? null : double.parse(_amount.text.trim()),
        amountText: _textMode ? _quantity.text.trim() : null,
        preparation: preparation.isEmpty ? null : preparation,
        allergenTags: _tagList(),
        enteredNutrition: _showNutrition
            ? EnteredNutrition(
                caloriesKcal: _number(_calories),
                proteinGrams: _number(_protein),
                carbohydrateGrams: _number(_carbs),
                fatGrams: _number(_fat),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget nutrient(
      TextEditingController controller,
      String label,
      String suffix,
      double max,
      String key,
    ) => TextFormField(
      key: Key(key),
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, suffixText: suffix),
      validator: _nutrient(max),
    );
    return NutritionFormDialog(
      title: _food == null ? 'Add food manually' : 'Edit food',
      content: Form(
        key: _form,
        child: Column(
          key: const Key('manual_food_form'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            TextFormField(
              key: const Key('manual_food_name'),
              controller: _name,
              maxLength: DietPlanFood.maxNameLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Food name',
                hintText: 'e.g. Homemade millet porridge',
              ),
              validator: (value) =>
                  _text(value, 'a food name', DietPlanFood.maxNameLength),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                label: 'Quantity mode',
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Amount')),
                    ButtonSegment(value: true, label: Text('Free text')),
                  ],
                  selected: {_textMode},
                  onSelectionChanged: (selection) =>
                      setState(() => _textMode = selection.single),
                ),
              ),
            ),
            if (_textMode)
              TextFormField(
                key: const Key('manual_food_quantity'),
                controller: _quantity,
                maxLength: DietPlanFood.maxAmountTextLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Quantity',
                  hintText: 'e.g. 1 small bowl, 2–3 pcs',
                ),
                validator: (value) => _text(
                  value,
                  'a quantity',
                  DietPlanFood.maxAmountTextLength,
                ),
              )
            else
              TextFormField(
                key: const Key('manual_food_amount'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Amount'),
                validator: (value) {
                  final parsed = double.tryParse(value?.trim() ?? '');
                  return parsed == null || !parsed.isFinite || parsed <= 0
                      ? 'Enter an amount greater than zero.'
                      : null;
                },
              ),
            TextFormField(
              key: const Key('manual_food_unit'),
              controller: _unit,
              maxLength: DietPlanFood.maxUnitLength,
              decoration: const InputDecoration(
                labelText: 'Unit',
                hintText: 'e.g. g, bowl, cup, piece',
              ),
              validator: (value) =>
                  _text(value, 'a unit', DietPlanFood.maxUnitLength),
            ),
            TextFormField(
              key: const Key('manual_food_preparation'),
              controller: _preparation,
              maxLength: DietPlanFood.maxPreparationLength,
              minLines: 1,
              maxLines: 3,
              keyboardType: TextInputType.text,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Preparation instructions (optional)',
                hintText: 'e.g. Cooked with water, no added sugar',
              ),
              validator: (value) => _text(
                value,
                'preparation instructions',
                DietPlanFood.maxPreparationLength,
                required: false,
              ),
            ),
            TextFormField(
              key: const Key('manual_food_tags'),
              controller: _tags,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Ingredients and allergens (optional)',
                hintText: 'e.g. Millet, Milk',
                helperText:
                    'Separate with commas. Used for the client’s allergy '
                    'check.',
                helperMaxLines: 2,
              ),
              validator: _validateTags,
            ),
            SwitchListTile(
              key: const Key('manual_food_nutrition_toggle'),
              contentPadding: EdgeInsets.zero,
              value: _showNutrition,
              title: const Text('Enter nutrition (optional)'),
              subtitle: const Text(
                'For this portion. Shown as entered by you; never added to '
                'calculated totals.',
              ),
              onChanged: (value) => setState(() => _showNutrition = value),
            ),
            if (_showNutrition) ...[
              nutrient(
                _calories,
                'Calories',
                'kcal',
                EnteredNutrition.maxCalories,
                'manual_food_calories',
              ),
              nutrient(
                _protein,
                'Protein',
                'g',
                EnteredNutrition.maxGrams,
                'manual_food_protein',
              ),
              nutrient(
                _carbs,
                'Carbohydrates',
                'g',
                EnteredNutrition.maxGrams,
                'manual_food_carbs',
              ),
              nutrient(
                _fat,
                'Fat',
                'g',
                EnteredNutrition.maxGrams,
                'manual_food_fat',
              ),
            ] else
              Text(
                'Without entered values, this food shows “Nutrition not '
                'entered”.',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('manual_food_save'),
          onPressed: _submit,
          child: Text(_food == null ? 'Add food' : 'Save food'),
        ),
      ],
    );
  }
}
