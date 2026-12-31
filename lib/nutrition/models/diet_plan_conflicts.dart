import '../../health_assessment/models/client_intake.dart';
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

/// Ingredient or diet token stored with a structured plan acknowledgement.
String dietPlanConflictTag(String key) {
  if (key.startsWith('allergy:')) return key.substring('allergy:'.length);
  if (key.startsWith('restriction:avoid:')) {
    return key.substring('restriction:avoid:'.length);
  }
  if (key.startsWith('restriction:')) {
    return key.substring('restriction:'.length);
  }
  return key;
}

bool hasUnacknowledgedDietPlanConflicts(
  Map<String, String> conflicts,
  Map<String, String> acknowledgements,
) => conflicts.keys.any((key) => (acknowledgements[key] ?? '').trim().isEmpty);

class DietPlanChecks {
  DietPlanChecks(ClientIntake? intake)
    : _allergies = intake?.allergies.map(_normalize).toList() ?? const [],
      _restrictions = intake == null
          ? const []
          : [
              ...dietPlanRestrictions(intake)
                  .expand((value) => value.split(RegExp(r'[,;\n]')))
                  .map(
                    (value) => _normalize(value).replaceAll(_negatedDiet, ''),
                  ),
              ..._preferenceDiets(intake),
            ],
      _reportedNutAllergy = (intake?.allergies ?? const [])
          .map(_normalize)
          .any(
            (allergy) =>
                (_hasPhrase(allergy, 'nut') || _hasPhrase(allergy, 'nuts')) &&
                !_hasPhrase(allergy, 'tree nut') &&
                !_hasPhrase(allergy, 'tree nuts'),
          );

  // Keep the inline warnings aligned with the server's diet_plan_conflicts.ts.
  static final _nonWord = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
  static final _negatedDiet = RegExp(r'\b(?:not|non) (?:vegan|vegetarian)\b');
  static final _pluralIes = RegExp(r'([^aeiou])ies$');
  static final _pluralS = RegExp(r'([^s])s$');
  static final _consonantY = RegExp(r'[^aeiou]y$');
  static const _aliases = [
    ['peanut', 'groundnut'],
    [
      'milk',
      'dairy',
      'cow milk',
      'cow s milk',
      'curd',
      'dahi',
      'yogurt',
      'yoghurt',
      'whey',
      'casein',
    ],
    ['egg', 'eggs'],
    ['soy', 'soya', 'soybean'],
    ['tree nut', 'tree nuts', 'almond', 'walnut', 'cashew', 'pistachio'],
    ['shellfish', 'crustacean', 'prawn', 'shrimp'],
    ['fish', 'salmon', 'tuna', 'trout', 'rohu', 'rahu'],
    ['wheat', 'gluten'],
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
    'crustacean',
    'prawn',
    'prawns',
    'shrimp',
    'salmon',
    'tuna',
    'trout',
    'rohu',
    'rahu',
    'turkey',
    'masu',
    'machha',
    'khasi',
    'kukhura',
    'sukuti',
    'crab',
    'lobster',
    'sausage',
    'ham',
    'bacon',
    'keema',
    'duck',
  };
  static const _nonVegan = {
    'milk',
    'egg',
    'eggs',
    'honey',
    'cheese',
    'yogurt',
    'yoghurt',
    'butter',
    'whey',
    'curd',
    'dahi',
    'paneer',
    'ghee',
    'cream',
    'casein',
    'dudh',
    'mohi',
  };

  final List<String> _allergies;
  final List<String> _restrictions;
  final bool _reportedNutAllergy;

  Map<String, String> call(DietPlanFood food) =>
      _conflicts(allergenTags: food.allergenTags, dietaryTag: food.dietaryTag);

  /// Checks a catalogue food used by the structured day-wise or flat editor.
  ///
  /// [typedAllergenTags] are allergen names written in a manual food's name
  /// or a preparation note: checked like tags, but they never change the
  /// food's dietary tag (as on the server).
  Map<String, String> structuredConflicts({
    required String foodId,
    required String name,
    required List<String> allergenTags,
    List<String> typedAllergenTags = const [],
  }) => _conflicts(
    allergenTags: [...allergenTags, ...typedAllergenTags],
    dietaryTag: structuredDietaryTag(
      foodId: foodId,
      name: name,
      allergenTags: allergenTags,
    ),
  );

  /// The server's `dietPlanAllergenKey` (`functions/src/diet_plan_conflicts.ts`):
  /// the English name of a known allergen group ("दूध" stays "दूध", "Eggs"
  /// becomes "egg"), else the singular normalized tag. Conflict IDs are
  /// `allergy:<key>`, so this must stay identical to the server.
  static String allergenKey(String value) {
    final tag = _normalize(value);
    if (tag.isEmpty) return '';
    final group = _aliases
        .where(
          (group) => group.any(
            (alias) =>
                _variants(alias).contains(tag) ||
                _variants(alias).contains(_singular(tag)),
          ),
        )
        .firstOrNull;
    return group?.first ?? _singular(tag);
  }

  /// Mirrors the server's dietary-tag inference for catalogue foods.
  static DietFoodCompatibility? structuredDietaryTag({
    required String foodId,
    required String name,
    List<String> allergenTags = const [],
  }) {
    final words = <String>{
      ..._foodWords(name),
      ..._foodWords(foodId),
      for (final tag in allergenTags) ..._foodWords(tag),
    };
    if (words.any(_nonVegetarian.contains)) {
      return DietFoodCompatibility.nonVegetarian;
    }
    if (words.any(_nonVegan.contains)) {
      return DietFoodCompatibility.vegetarian;
    }
    return null;
  }

  Map<String, String> _conflicts({
    required List<String> allergenTags,
    DietFoodCompatibility? dietaryTag,
  }) {
    final conflicts = <String, String>{};
    final ingredients = <String>{};
    for (final rawTag in allergenTags) {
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
      final allergyConflict =
          _allergies.any(
            (allergy) => names.any((name) => _hasPhrase(allergy, name)),
          ) ||
          ((key == 'peanut' || key == 'tree nut') && _reportedNutAllergy) ||
          (key == 'tree nut' &&
              _allergies.any(
                (allergy) =>
                    _hasPhrase(allergy, 'tree nut') ||
                    _hasPhrase(allergy, 'tree nuts'),
              ));
      if (allergyConflict) {
        conflicts['allergy:$key'] = dietPlanConflictLabel(
          'allergy:$key',
          aliases?.first ?? rawTag,
        );
      }
      final restrictionNames = _aliasGroup(key)
          .expand(_variants)
          .where((name) => name.isNotEmpty)
          .toList();
      final restrictionConflict = _restrictions.any(
        (restriction) =>
            restrictionNames.any(
              (name) =>
                  restriction == name ||
                  _avoidPhrases(name)
                      .any((phrase) => _hasPhrase(restriction, phrase)),
            ) ||
            ((key == 'peanut' || key == 'tree nut') &&
                _restrictions.any(
                  (restriction) => [
                    'no nuts',
                    'avoid nuts',
                    'nut free',
                    'nuts free',
                  ].any((phrase) => _hasPhrase(restriction, phrase)),
                )),
      );
      if (restrictionConflict) {
        conflicts['restriction:avoid:$key'] = dietPlanConflictLabel(
          'restriction:avoid:$key',
          aliases?.first ?? rawTag,
        );
      }
    }
    final containsMeat =
        dietaryTag == DietFoodCompatibility.nonVegetarian ||
        ingredients.any(_nonVegetarian.contains);
    final containsAnimalProducts =
        containsMeat ||
        dietaryTag == DietFoodCompatibility.vegetarian ||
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

  static Iterable<String> _preferenceDiets(ClientIntake intake) sync* {
    final diet = RegExp(r'^(?:vegetarian|vegan)(?: diet)?$');
    for (final section in intake.sections) {
      for (final field in section.fields) {
        final label = field.label.toLowerCase();
        if (label != 'food preferences' && label != 'most enjoyed foods') {
          continue;
        }
        for (final entry in field.value.split(RegExp(r'[,;\n]'))) {
          final value = _normalize(entry);
          if (diet.hasMatch(value)) {
            yield value.replaceFirst(RegExp(r' diet$'), '');
          }
        }
      }
    }
  }

  static Iterable<String> _aliasGroup(String key) => _aliases
      .where((group) => group.first == key)
      .expand((group) => group)
      .followedBy([key])
      .toSet();

  static Iterable<String> _avoidPhrases(String name) => [
    'no $name',
    'avoid $name',
    '$name free',
    'low $name',
  ];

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

  static Iterable<String> _foodWords(String value) =>
      _normalize(value).split(' ').where((word) => word.isNotEmpty);
}
