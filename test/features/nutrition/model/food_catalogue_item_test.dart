import 'package:fitnep/model/nutrition/food_catalogue_item.dart';
import 'package:flutter_test/flutter_test.dart';

const _catalogueEntry = {
  'id': 'test-food',
  'name': 'Test food',
  'standard_portion_size': 100,
  'standard_portion_unit': 'g',
  'calories_kcal': 150,
  'protein_g': 5.5,
  'carbohydrates_g': 23,
  'fat_g': 4,
  'allergen_tags': ['milk'],
  'is_custom': false,
};

void main() {
  test('round-trips a standard portion and its nutrition and allergens', () {
    final food = FoodCatalogueItem.fromJson(_catalogueEntry);

    expect(food.standardPortionSize, 100);
    expect(food.standardPortionUnit, 'g');
    expect(food.proteinGrams, 5.5);
    expect(food.allergenTags, ['milk']);
    expect(food.isCustom, isFalse);
    expect(food.toJson(), _catalogueEntry);
  });

  test('keeps missing nutrition distinct from a measured zero', () {
    final json = {..._catalogueEntry, 'fat_g': 0, 'is_custom': true}
      ..remove('protein_g');
    final food = FoodCatalogueItem.fromJson(json);

    expect(food.proteinGrams, isNull);
    expect(food.fatGrams, 0);
    expect(food.isCustom, isTrue);
    expect(FoodCatalogueItem.fromJson(food.toJson()).proteinGrams, isNull);
  });

  test('rejects invalid portions, nutrition, and allergen data', () {
    const invalidFields = <String, Object>{
      'standard_portion_size': 0,
      'standard_portion_unit': ' ',
      'calories_kcal': double.infinity,
      'protein_g': -1,
      'fat_g': '0',
      'allergen_tags': [42],
    };

    for (final field in invalidFields.entries) {
      expect(
        () => FoodCatalogueItem.fromJson({
          ..._catalogueEntry,
          field.key: field.value,
        }),
        throwsFormatException,
        reason: field.key,
      );
    }
  });
}
