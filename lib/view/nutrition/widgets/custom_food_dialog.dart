import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../repo/nutrition/food_catalogue_repository.dart';

class CustomFoodDialog extends ConsumerStatefulWidget {
  const CustomFoodDialog({required this.initialName, super.key});

  final String initialName;

  @override
  ConsumerState<CustomFoodDialog> createState() => _CustomFoodDialogState();
}

class _CustomFoodDialogState extends ConsumerState<CustomFoodDialog> {
  final _form = GlobalKey<FormState>();
  final _details = <String, dynamic>{'standard_portion_unit': 'g'};
  bool _saving = false;
  String? _error;

  List<String> _tags(String? text) => (text ?? '')
      .split(',')
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toList();

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    _form.currentState!.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final food = await ref
          .read(foodCatalogueRepositoryProvider)
          .createCustom(_details);
      if (mounted) Navigator.of(context).pop(food);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error.toString();
        });
      }
    }
  }

  Widget _numberField(
    String key,
    String label, {
    String? initialValue,
    bool positive = false,
  }) {
    return TextFormField(
      initialValue: initialValue,
      enabled: !_saving,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        hintText: positive ? 'e.g. 100' : 'e.g. 0',
      ),
      validator: (text) {
        final number = double.tryParse(text?.trim() ?? '');
        if (number == null ||
            !number.isFinite ||
            number < 0 ||
            (positive && number == 0)) {
          return positive ? 'Enter a positive amount.' : 'Enter zero or more.';
        }
        return null;
      },
      onSaved: (text) => _details[key] = double.parse(text!.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: const Text('Add custom food'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                TextFormField(
                  initialValue: widget.initialName,
                  maxLength: 120,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Food name',
                    hintText: 'e.g. Homemade lentil soup',
                  ),
                  validator: (text) =>
                      (text ?? '').trim().isEmpty ? 'Enter a food name.' : null,
                  onSaved: (text) => _details['name'] = text!.trim(),
                ),
                _numberField(
                  'standard_portion_size',
                  'Standard portion size',
                  initialValue: '100',
                  positive: true,
                ),
                DropdownButtonFormField<String>(
                  initialValue: 'g',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Portion unit'),
                  items: const [
                    DropdownMenuItem(value: 'g', child: Text('Grams (g)')),
                    DropdownMenuItem(
                      value: 'ml',
                      child: Text('Millilitres (ml)'),
                    ),
                    DropdownMenuItem(value: 'piece', child: Text('Piece')),
                    DropdownMenuItem(value: 'serving', child: Text('Serving')),
                  ],
                  onChanged: _saving ? null : (_) {},
                  onSaved: (unit) => _details['standard_portion_unit'] = unit,
                ),
                Text(
                  'Nutrition per standard portion',
                  style: theme.textTheme.titleSmall,
                ),
                _numberField('calories_kcal', 'Calories (kcal)'),
                _numberField('protein_g', 'Protein (g)'),
                _numberField('carbohydrates_g', 'Carbs (g)'),
                _numberField('fat_g', 'Fat (g)'),
                TextFormField(
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Allergens (comma-separated)',
                    hintText: 'e.g. milk, wheat, sesame',
                    helperText: 'Leave blank if the ingredients have no known allergens.',
                    helperMaxLines: 3,
                  ),
                  validator: (value) {
                    final tags = _tags(value);
                    return tags.length > 30 ||
                            tags.any((tag) => tag.length > 60)
                        ? 'Use up to 30 tags, up to 60 characters each.'
                        : null;
                  },
                  onSaved: (value) => _details['allergen_tags'] = _tags(value),
                ),
                if (_error case final String message)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      message,
                      style: TextStyle(color: theme.colorScheme.error),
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
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save custom food'),
          ),
        ],
      ),
    );
  }
}
