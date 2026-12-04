import '../health_assessment/client_intake.dart';
import 'diet_plan.dart';

Iterable<String> dietPlanRestrictions(ClientIntake intake) sync* {
  for (final section in intake.sections) {
    final isRestrictions = section.title.toLowerCase() == 'restrictions';
    for (final field in section.fields) {
      final label = field.label.toLowerCase();
      if (label == 'restrictions' ||
          label == 'dietary restrictions' ||
          (isRestrictions &&
              label != 'food preferences' &&
              label != 'dietary preferences')) {
        yield field.value;
      }
    }
  }
}

String dietPlanConflictLabel(String key, [String? tag]) {
  if (key.startsWith('allergy:')) {
    return 'Allergy conflict: ${tag ?? key.substring('allergy:'.length)}';
  }
  if (key.startsWith('restriction:avoid:')) {
    return 'Dietary restriction: '
        '${tag ?? key.substring('restriction:avoid:'.length)}';
  }
  final diet = key.substring('restriction:'.length);
  return "Conflicts with the client's $diet diet";
}

class DietPlanChecks {
  DietPlanChecks(ClientIntake? intake)
    : _allergies = intake?.allergies.map(_normalize).toList() ?? const [],
      _restrictions = intake == null
          ? const []
          : dietPlanRestrictions(intake)
                .map((value) => _normalize(value).replaceAll(_negatedDiet, ''))
                .toList();

  // Keep the inline warnings aligned with the server's diet_plan_conflicts.ts.
  static final _nonWord = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
  static final _negatedDiet = RegExp(r'\b(?:not|non) (?:vegan|vegetarian)\b');
  static final _pluralIes = RegExp(r'([^aeiou])ies$');
  static final _pluralS = RegExp(r'([^s])s$');
  static final _consonantY = RegExp(r'[^aeiou]y$');
  static const _aliases = [
    ['peanut', 'groundnut'],
    ['milk', 'dairy', 'cow milk', 'cow s milk'],
    ['soy', 'soya', 'soybean'],
    ['tree nut'],
    ['shellfish', 'crustacean'],
  ];
  static const _nonVegetarian = {
    'meat',
    'poultry',
    'fish',
    'shellfish',
    'seafood',
    'chicken',
    'beef',
    'pork',
    'lamb',
    'mutton',
    'goat',
    'gelatin',
  };
  static const _nonVegan = {
    'milk',
    'egg',
    'honey',
    'cheese',
    'yogurt',
    'butter',
    'whey',
  };

  final List<String> _allergies;
  final List<String> _restrictions;

  Map<String, String> call(DietPlanFood food) {
    final conflicts = <String, String>{};
    final ingredients = <String>{};
    for (final rawTag in food.allergenTags) {
      final tag = _normalize(rawTag);
      if (tag.isEmpty) continue;
      final aliases = _aliases
          .where(
            (group) => group.any((alias) => _variants(alias).contains(tag)),
          )
          .firstOrNull;
      final key = aliases?.first ?? _singular(tag);
      final names = (aliases ?? [tag])
          .expand(_variants)
          .where((name) => name.isNotEmpty)
          .toList();
      ingredients.add(key);
      if (_allergies.any(
        (allergy) => names.any((name) => _hasPhrase(allergy, name)),
      )) {
        conflicts['allergy:$key'] = dietPlanConflictLabel(
          'allergy:$key',
          aliases?.first ?? rawTag,
        );
      }
      if (_restrictions.any(
        (restriction) => names.any(
          (name) =>
              restriction == name ||
              [
                'no $name',
                'avoid $name',
                '$name free',
              ].any((phrase) => _hasPhrase(restriction, phrase)),
        ),
      )) {
        conflicts['restriction:avoid:$key'] = dietPlanConflictLabel(
          'restriction:avoid:$key',
          aliases?.first ?? rawTag,
        );
      }
    }
    final containsMeat =
        food.dietaryTag == DietFoodCompatibility.nonVegetarian ||
        ingredients.any(_nonVegetarian.contains);
    final containsAnimalProducts =
        containsMeat ||
        food.dietaryTag == DietFoodCompatibility.vegetarian ||
        ingredients.any(_nonVegan.contains);
    if (containsAnimalProducts &&
        _restrictions.any((value) => _hasPhrase(value, 'vegan'))) {
      conflicts['restriction:vegan'] = dietPlanConflictLabel(
        'restriction:vegan',
      );
    } else if (containsMeat &&
        _restrictions.any((value) => _hasPhrase(value, 'vegetarian'))) {
      conflicts['restriction:vegetarian'] = dietPlanConflictLabel(
        'restriction:vegetarian',
      );
    }
    return conflicts;
  }

  bool hasUnacknowledgedWarning(DietPlanMeal meal) => meal.foods.any(
    (food) => call(food).keys
        .any((key) => food.acknowledgements[key]?.trim().isNotEmpty != true),
  );

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(_nonWord, ' ').trim();

  static String _singular(String tag) => tag
      .replaceFirstMapped(_pluralIes, (match) => '${match[1]}y')
      .replaceFirstMapped(_pluralS, (match) => match[1]!);

  static List<String> _variants(String tag) {
    final base = _singular(tag);
    final plural = _consonantY.hasMatch(base)
        ? '${base.substring(0, base.length - 1)}ies'
        : '${base}s';
    return [tag, base, plural];
  }

  static bool _hasPhrase(String text, String phrase) =>
      ' $text '.contains(' $phrase ');
}
