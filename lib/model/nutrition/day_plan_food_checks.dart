import '../authorization/diet_plan.dart' as structured;
import '../authorization/diet_plan_conflicts.dart';
import '../health_assessment/client_intake.dart';
import 'diet_plan_food.dart';

/// What the builder warns about for one food in a day-wise plan.
typedef DayPlanFoodWarnings = ({bool allergy, List<String> restrictions});

/// On-screen checks of day-wise plan foods against the client's intake.
///
/// These warnings help the dietitian while editing; they never replace the
/// server's checks.
///
/// * Allergies mirror the server's day-plan rule
///   (`foodsMatchingReportedAllergies` in `functions/src/plan_food_allergies.ts`):
///   allergen tags, allergens named in a manually typed food's name or a
///   preparation note, and whole allergy answers found in that typed text.
/// * Dietary restrictions (vegetarian, vegan, "no …") reuse the structured
///   plan checker [DietPlanChecks].
///
/// [conflicts] gives the server's conflict keys. The server refuses to
/// submit or publish a plan while a conflict has no written acknowledgement.
class DayPlanFoodChecks {
  DayPlanFoodChecks(ClientIntake? intake)
    : _answers = [
        for (final answer in intake?.allergies ?? const <String>[])
          if (_normalize(answer) case final text when text.isNotEmpty)
            ' $text ',
      ],
      _restrictions = intake == null
          ? const []
          : dietPlanRestrictions(intake)
                .where((value) => value.trim().isNotEmpty)
                .toList(),
      _prefersVegetarian =
          intake?.sections.any(
            (section) => section.fields.any(
              (field) =>
                  field.label.toLowerCase() == 'food preference' &&
                  _normalize(field.value) == 'vegetarian',
            ),
          ) ??
          false,
      _structured = DietPlanChecks(intake) {
    _allergens = {
      for (final answer in _answers)
        for (final match in _mentions.allMatches(answer)) _aliases[match[0]!]!,
    };
    _reportedNut = _allergens.any(
      (allergen) =>
          allergen == 'peanut' ||
          allergen == 'tree nut' ||
          _categories[allergen] == 'tree nut',
    );
  }

  final List<String> _answers;
  final List<String> _restrictions;
  final DietPlanChecks _structured;

  /// "Food preference: Vegetarian" from the intake. The structured checker
  /// reads only "Dietary restrictions", so this is checked here as well.
  final bool _prefersVegetarian;
  late final Set<String> _allergens;
  late final bool _reportedNut;

  bool get hasAllergies => _answers.isNotEmpty;
  bool get hasRestrictions => _restrictions.isNotEmpty || _prefersVegetarian;

  DayPlanFoodWarnings call(DietPlanFood food) =>
      (allergy: allergyConflict(food), restrictions: restrictionWarnings(food));

  /// The conflict key the server uses when a manual food's name or a
  /// preparation note matches a reported allergy without a known allergen
  /// name (`reportedAllergyConflict` in `diet_plan_workflow.ts`).
  static const reportedAllergyKey = 'allergy:reported';

  /// The server's conflicts for this food, by conflict ID: the IDs a
  /// written acknowledgement must name before the plan can be submitted or
  /// published (`catalogueFoodConflicts` in `diet_plan_workflow.ts`).
  ///
  /// The server builds them in three steps, mirrored here in order:
  /// 1. The English checker ([DietPlanChecks]) over the food's tags plus
  ///    the allergens typed in its name or preparation note.
  /// 2. `addLocalizedAllergyConflicts`: each of those tags that matches a
  ///    reported allergy through the Nepali and romanised names (for
  ///    example दूध, dudh, अण्डा, बदाम) adds `allergy:<key>`, where `<key>`
  ///    is [DietPlanChecks.allergenKey] of the tag.
  /// 3. [reportedAllergyKey], only when no allergy ID was found and the
  ///    typed text alone matches a reported allergy.
  ///
  /// [allergenTags] replaces the food's own tags, for example with the
  /// catalogue's current tags.
  Map<String, String> conflicts(
    DietPlanFood food, {
    List<String>? allergenTags,
  }) {
    final tags = allergenTags ?? food.allergenTags;
    final typed = typedAllergenMentions(food);
    final found = {
      ..._structured.structuredConflicts(
        foodId: food.foodId,
        name: food.name,
        allergenTags: tags,
        typedAllergenTags: typed,
      ),
    };
    if (_answers.isNotEmpty) {
      for (final tag in [...tags, ...typed]) {
        if (!_termMatchesReported(tag)) continue;
        final key = DietPlanChecks.allergenKey(tag);
        if (key.isEmpty) continue;
        found.putIfAbsent('allergy:$key', () => 'Allergy conflict: $key');
      }
    }
    if (!found.keys.any((key) => key.startsWith('allergy:')) &&
        allergyConflict(food, typedTextOnly: true)) {
      found[reportedAllergyKey] =
          'Allergy conflict: matches a reported allergy';
    }
    return found;
  }

  /// Allergen names typed in a manual food's name or a preparation note,
  /// as the server's `typedAllergenMentions` finds them (catalogue tags are
  /// not included).
  List<String> typedAllergenMentions(DietPlanFood food) => [
    for (final text in _typedText(food))
      for (final match in _mentions.allMatches(text)) match[0]!.trim(),
  ];

  /// True when this food matches the client's reported allergies: by its
  /// tags, or by allergens written in a manual food's name or preparation
  /// note. With [typedTextOnly], tags are ignored.
  bool allergyConflict(DietPlanFood food, {bool typedTextOnly = false}) {
    if (_answers.isEmpty) return false;
    final typed = _typedText(food);
    if (typed.any((text) => _answers.any(text.contains))) return true;
    return [
      if (!typedTextOnly) ...food.allergenTags,
      ...typedAllergenMentions(food),
    ].any(_termMatchesReported);
  }

  /// One tag or typed allergen name against the reported allergies: the tag
  /// branch of the server's `foodsMatchingReportedAllergies`.
  bool _termMatchesReported(String tag) {
    if (_answers.isEmpty) return false;
    final normalized = _normalize(tag);
    if (normalized.isEmpty) return false;
    final allergen = _aliases[normalized];
    if (allergen == null) {
      return _answers.any((answer) => answer.contains(' $normalized '));
    }
    final category = _categories[allergen] ?? allergen;
    return _allergens.contains(allergen) ||
        _allergens.contains(category) ||
        (_allergens.contains('nut') &&
            (category == 'tree nut' || allergen == 'peanut')) ||
        (allergen == 'nut' && _reportedNut);
  }

  /// Advisory restriction warnings, for example
  /// "Conflicts with the client's vegetarian diet".
  ///
  /// Unlike the allergy check, this also reads catalogue food names: the
  /// catalogue tags allergens only, so "Chicken breast" has no meat tag.
  List<String> restrictionWarnings(DietPlanFood food) {
    if (!hasRestrictions) return const [];
    final typed = [
      if (!food.isManual) ' ${_normalize(food.name)} ',
      ..._typedText(food),
    ];
    final tags = {
      ...food.allergenTags,
      for (final text in typed) ...[
        for (final match in _mentions.allMatches(text)) ...[
          _aliases[match[0]!]!,
          ?_categories[_aliases[match[0]!]!],
        ],
        for (final entry in _ingredientWords.entries)
          if (text.contains(' ${entry.key} ')) entry.value,
      ],
    };
    final conflicts = _structured(
      structured.DietPlanFood(
        name: food.name,
        portion: food.portionLabel,
        allergenTags: tags.toList(),
      ),
    );
    final warnings = [
      for (final entry in conflicts.entries)
        if (entry.key.startsWith('restriction:')) entry.value,
    ];
    if (_prefersVegetarian &&
        !conflicts.containsKey('restriction:vegetarian') &&
        !conflicts.containsKey('restriction:vegan') &&
        tags.any((tag) => _meat.contains(_normalize(tag)))) {
      warnings.add("Conflicts with the client's vegetarian food preference");
    }
    return warnings;
  }

  static const _meat = {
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
    'salmon',
    'tuna',
    'trout',
    'rohu',
  };

  /// Typed text, normalized and padded: a manual food's name and any
  /// preparation note. A catalogue food is checked by its tags only, plus
  /// its preparation note when one is given.
  static List<String> _typedText(DietPlanFood food) => [
    if (food.isManual) food.name,
    ?food.preparation,
  ].map((text) => ' ${_normalize(text)} ').toList();

  static final _nonWord = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
  static final _joiners = RegExp('[\u200C\u200D]');

  /// The server's `normalizeFoodName`, except Unicode compatibility
  /// normalization (NFKC), which Dart does not provide.
  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(_joiners, '')
      .replaceAll(_nonWord, ' ')
      .trim();

  // Parity requirement: kept identical to `names` (and `categories` below)
  // in functions/src/plan_food_allergies.ts. Conflict IDs depend on it, so
  // change both together; day_plan_food_checks_test.dart checks the IDs.
  static const _names = [
    [
      'milk',
      'dairy',
      'whey',
      'casein',
      'dudh',
      'दूध',
      'dahi',
      'दही',
      'curd',
      'yogurt',
      'yoghurt',
    ],
    ['egg', 'eggs', 'अण्डा', 'अन्डा'],
    ['peanut', 'peanuts', 'groundnut', 'groundnuts', 'मुम्फली', 'भुइँ बदाम'],
    ['tree nut', 'tree nuts', 'treenut', 'treenuts'],
    ['nut', 'nuts'],
    ['almond', 'almonds', 'almond milk', 'बदाम'],
    ['walnut', 'walnuts', 'ओखर'],
    ['cashew', 'cashews', 'काजु'],
    ['pistachio', 'pistachios', 'पिस्ता'],
    ['fish', 'माछा'],
    ['salmon'],
    ['tuna'],
    ['trout'],
    ['rohu', 'rahu', 'रहु', 'रहु माछा', 'rahu machha'],
    ['crustacean', 'crustaceans', 'shellfish'],
    ['prawn', 'prawns', 'shrimp', 'झिँगे माछा'],
    ['wheat', 'गहुँ'],
    ['barley', 'जौ', 'उवा'],
    [
      'soy',
      'soya',
      'soybean',
      'soybeans',
      'soy beans',
      'soya beans',
      'soy milk',
      'soya milk',
      'भटमास',
    ],
    ['sesame', 'तिल'],
    ['mustard', 'तोरी'],
    ['buckwheat', 'फापर'],
    ['oat', 'oats', 'oat milk', 'ओट्स'],
    ['lentil', 'lentils', 'मसुरो'],
    ['chickpea', 'chickpeas', 'चना'],
    ['mung bean', 'mung beans', 'मुग'],
    ['kiwi', 'kiwifruit', 'किवी'],
  ];

  static const _categories = {
    'almond': 'tree nut',
    'walnut': 'tree nut',
    'cashew': 'tree nut',
    'pistachio': 'tree nut',
    'salmon': 'fish',
    'tuna': 'fish',
    'trout': 'fish',
    'rohu': 'fish',
    'prawn': 'crustacean',
  };

  /// Typed words the restriction check reads as ingredients, mapped to the
  /// tags [DietPlanChecks] understands. Advisory and deliberately short.
  static const _ingredientWords = {
    'meat': 'meat',
    'मासु': 'meat',
    'masu': 'meat',
    'buff': 'meat',
    'kukhura': 'chicken',
    'machha': 'fish',
    'chicken': 'chicken',
    'कुखुरा': 'chicken',
    'mutton': 'mutton',
    'goat': 'goat',
    'khasi': 'goat',
    'खसी': 'goat',
    'pork': 'pork',
    'beef': 'beef',
    'lamb': 'lamb',
    'gelatin': 'gelatin',
    'honey': 'honey',
    'cheese': 'cheese',
    'paneer': 'milk',
    'ghee': 'milk',
    'घ्यू': 'milk',
    'butter': 'butter',
  };

  static final Map<String, String> _aliases = {
    for (final group in _names)
      for (final name in group) _normalize(name): group.first,
  };

  // Prefer a complete phrase over a shorter name inside it.
  static final RegExp _mentions = RegExp(
    '(?<!\\S)(?:${(_aliases.keys.toList()..sort((a, b) => b.length - a.length)).map(RegExp.escape).join('|')})(?!\\S)',
    unicode: true,
  );
}
