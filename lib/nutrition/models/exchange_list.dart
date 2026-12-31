import 'diet_plan_food.dart' show DietPlanFood;

/// Optional labels a dietitian can file an exchange list under (US21). A
/// label is for filtering only; it never implies nutritional equivalence.
enum ExchangeFoodGroup {
  cerealsGrains('cereals_grains', 'Cereals and grains'),
  pulsesLegumes('pulses_legumes', 'Pulses and legumes'),
  milkDairy('milk_dairy', 'Milk and dairy'),
  meatFishEgg('meat_fish_egg', 'Meat, fish and eggs'),
  vegetables('vegetables', 'Vegetables'),
  fruits('fruits', 'Fruits'),
  fatsOilsNuts('fats_oils_nuts', 'Fats, oils and nuts'),
  other('other', 'Other');

  const ExchangeFoodGroup(this.apiName, this.label);

  final String apiName;
  final String label;

  /// Null when the list has no group.
  static ExchangeFoodGroup? parse(Object? value) {
    if (value == null) return null;
    for (final group in values) {
      if (group.apiName == value) return group;
    }
    throw const FormatException('Invalid food group.');
  }
}

enum ExchangeListStatus {
  active('active', 'Active'),
  archived('archived', 'Archived');

  const ExchangeListStatus(this.apiName, this.label);

  final String apiName;
  final String label;

  static ExchangeListStatus parse(Object? value) {
    for (final status in values) {
      if (status.apiName == value) return status;
    }
    throw const FormatException('Invalid exchange list status.');
  }
}

/// One food the dietitian chose for a list, with the portion they set. The
/// server supplies the food's name, unit and allergen tags.
class ExchangeAlternative {
  const ExchangeAlternative({required this.food, this.allergenTags = const []});

  final DietPlanFood food;
  final List<String> allergenTags;

  static List<ExchangeAlternative> readList(Object? value) {
    if (value is! List) throw const FormatException('Invalid alternatives.');
    final foods = DietPlanFood.readList(value);
    return [
      for (final (index, food) in foods.indexed)
        ExchangeAlternative(
          food: food,
          allergenTags: _tags((value[index] as Map)['allergen_tags']),
        ),
    ];
  }

  static List<String> _tags(Object? value) {
    if (value == null) return const [];
    if (value is! List || value.any((tag) => tag is! String)) {
      throw const FormatException('Invalid allergen tags.');
    }
    return List.unmodifiable(value.cast<String>());
  }

  /// The portion to offer in a plan that already holds [planFoods], by ID.
  ///
  /// When a plan saves, the server keeps the plan's own details for a food it
  /// already holds, so the offered portion uses those. A numeric portion for a
  /// food the plan measures in another unit would change meaning, so that
  /// throws [ExchangeUnitConflict].
  DietPlanFood toPlanFood({Map<String, DietPlanFood> planFoods = const {}}) {
    final saved = planFoods[food.foodId];
    if (saved != null && saved.unit != food.unit && food.amount != null) {
      throw ExchangeUnitConflict(
        foodName: food.name,
        planUnit: saved.unit,
        listUnit: food.unit,
      );
    }
    final source =
        saved != null && (saved.nutrition != null || saved.unit != food.unit)
        ? saved
        : food;
    return DietPlanFood(
      foodId: food.foodId,
      name: source.name,
      unit: source.unit,
      amount: food.amount,
      amountText: food.amountText,
      nutrition: source.nutrition,
      allergenTags: source.allergenTags,
      acknowledgements: saved != null ? saved.acknowledgements : const {},
    );
  }
}

/// A plan already measures a list food in a different unit.
class ExchangeUnitConflict implements Exception {
  const ExchangeUnitConflict({
    required this.foodName,
    required this.planUnit,
    required this.listUnit,
  });

  final String foodName;
  final String planUnit;
  final String listUnit;
}

/// A dietitian's own exchange list: food alternatives they chose by hand,
/// each with its own portion. It holds no client, plan or health information
/// and makes no claim that the alternatives are equivalent.
class ExchangeList {
  const ExchangeList({
    required this.id,
    required this.name,
    required this.description,
    required this.alternatives,
    required this.status,
    required this.revision,
    this.foodGroup,
    this.createdAt,
    this.updatedAt,
    this.archivedAt,
  });

  static const maxNameLength = 60;
  static const maxDescriptionLength = 300;
  static const minAlternatives = 2;
  static const maxAlternatives = 30;
  static const maxAmount = 10000;

  final String id;
  final String name;
  final String description;
  final ExchangeFoodGroup? foodGroup;
  final List<ExchangeAlternative> alternatives;
  final ExchangeListStatus status;
  final int revision;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;

  bool get isArchived => status == ExchangeListStatus.archived;

  bool containsFood(String foodId) =>
      alternatives.any((alternative) => alternative.food.foodId == foodId);

  /// The other foods in this list, for replacing [foodId]; empty when the
  /// list does not contain it.
  List<ExchangeAlternative> alternativesFor(String foodId) =>
      containsFood(foodId)
      ? [
          for (final alternative in alternatives)
            if (alternative.food.foodId != foodId) alternative,
        ]
      : const [];

  factory ExchangeList.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final description = json['description'];
    final revision = json['revision'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Invalid exchange list ID.');
    }
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Invalid exchange list name.');
    }
    if (description is! String || description.trim().isEmpty) {
      throw const FormatException('Invalid exchange list description.');
    }
    if (revision is! int || revision < 1) {
      throw const FormatException('Invalid exchange list revision.');
    }
    return ExchangeList(
      id: id,
      name: name.trim(),
      description: description.trim(),
      foodGroup: ExchangeFoodGroup.parse(json['food_group']),
      alternatives: List.unmodifiable(
        ExchangeAlternative.readList(json['items']),
      ),
      status: ExchangeListStatus.parse(json['status']),
      revision: revision,
      createdAt: _time(json['created_at']),
      updatedAt: _time(json['updated_at']),
      archivedAt: _time(json['archived_at']),
    );
  }

  static DateTime? _time(Object? value) {
    if (value == null) return null;
    if (value is! String) throw const FormatException('Invalid date.');
    return DateTime.parse(value);
  }
}

/// What a dietitian saves; only list fields and food portions are sent.
class ExchangeListDraft {
  const ExchangeListDraft({
    required this.name,
    required this.description,
    required this.foods,
    this.foodGroup,
  });

  final String name;
  final String description;
  final ExchangeFoodGroup? foodGroup;
  final List<DietPlanFood> foods;

  Map<String, dynamic> toJson() => {
    'name': name.trim(),
    'description': description.trim(),
    'food_group': ?foodGroup?.apiName,
    'items': [
      for (final food in foods)
        {
          'food_id': food.foodId,
          'amount': ?food.amount,
          'amount_text': ?food.amountText,
        },
    ],
  };
}

/// The lists for one filter plus the dietitian's overall counts and limits.
class ExchangeListCollection {
  const ExchangeListCollection({
    required this.lists,
    required this.activeCount,
    required this.archivedCount,
    required this.activeMax,
    required this.archivedMax,
  });

  final List<ExchangeList> lists;
  final int activeCount;
  final int archivedCount;
  final int activeMax;
  final int archivedMax;

  bool get activeFull => activeCount >= activeMax;

  factory ExchangeListCollection.fromJson(Map<String, dynamic> json) {
    final lists = json['lists'];
    final counts = json['counts'];
    final limits = json['limits'];
    if (lists is! List || counts is! Map || limits is! Map) {
      throw const FormatException('Invalid exchange lists.');
    }
    int count(Object? value) {
      if (value is! int || value < 0) {
        throw const FormatException('Invalid exchange list count.');
      }
      return value;
    }

    return ExchangeListCollection(
      lists: List.unmodifiable(
        lists.map((list) {
          if (list is! Map) throw const FormatException('Invalid list.');
          return ExchangeList.fromJson(Map<String, dynamic>.from(list));
        }),
      ),
      activeCount: count(counts['active']),
      archivedCount: count(counts['archived']),
      activeMax: count(limits['active_max']),
      archivedMax: count(limits['archived_max']),
    );
  }
}
