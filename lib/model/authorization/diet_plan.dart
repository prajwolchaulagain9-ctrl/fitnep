enum DietMealType {
  earlyMorning('Early Morning'),
  breakfast('Breakfast'),
  lunch('Lunch'),
  snack('Snack'),
  dinner('Dinner');

  const DietMealType(this.label);

  final String label;

  String get apiValue => this == earlyMorning ? 'early_morning' : name;

  static DietMealType fromApi(String value) =>
      value == 'early_morning' ? earlyMorning : values.byName(value);
}

final _mealTime = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');

bool isMealTime(String value) => value.length == 5 && _mealTime.hasMatch(value);

enum DietFoodCompatibility {
  vegan('vegan', 'Vegan'),
  vegetarian('vegetarian', 'Vegetarian only'),
  nonVegetarian('non_vegetarian', 'Non-vegetarian');

  const DietFoodCompatibility(this.value, this.label);

  final String value;
  final String label;
}

class DietPlanFood {
  const DietPlanFood({
    required this.name,
    required this.portion,
    this.allergenTags = const [],
    this.dietaryTag,
    this.acknowledgements = const {},
  });

  factory DietPlanFood.fromJson(Map<String, dynamic> json) => DietPlanFood(
    name: json['name'] as String,
    portion: json['portion'] as String,
    allergenTags: List<String>.from(json['allergen_tags'] as List? ?? []),
    dietaryTag: DietFoodCompatibility.values
        .where((tag) => tag.value == json['dietary_tag'])
        .firstOrNull,
    acknowledgements: {
      for (final entry in json['acknowledgements'] as List? ?? [])
        entry['conflict'] as String: entry['reason'] as String,
    },
  );

  final String name;
  final String portion;
  final List<String> allergenTags;
  final DietFoodCompatibility? dietaryTag;
  final Map<String, String> acknowledgements;

  Map<String, Object> toJson() => {
    'name': name,
    'portion': portion,
    if (allergenTags.isNotEmpty) 'allergen_tags': allergenTags,
    if (dietaryTag case final tag?) 'dietary_tag': tag.value,
    if (acknowledgements.isNotEmpty)
      'acknowledgements': [
        for (final entry in acknowledgements.entries)
          {'conflict': entry.key, 'reason': entry.value},
      ],
  };
}

class DietPlanMeal {
  const DietPlanMeal({
    required this.type,
    this.time = '',
    required this.foods,
    required this.notes,
  });

  static const maxFoods = 12;

  factory DietPlanMeal.fromJson(Map<String, dynamic> json) => DietPlanMeal(
    type: DietMealType.fromApi(json['type'] as String),
    // Meal times are optional; older plans may still carry one.
    time: json['time'] as String? ?? '',
    foods: [
      for (final food in json['foods'] as List)
        DietPlanFood.fromJson(Map<String, dynamic>.from(food as Map)),
    ],
    notes: json['notes'] as String? ?? '',
  );

  final DietMealType type;

  /// Kept for compatibility with plans saved before meal times were removed.
  /// New meals leave it empty and the UI never requires it.
  final String time;
  final List<DietPlanFood> foods;
  final String notes;

  Map<String, Object> toJson() => {
    'type': type.apiValue,
    if (time.isNotEmpty) 'time': time,
    'foods': foods.map((food) => food.toJson()).toList(),
    'notes': notes,
  };
}

class DietPlanDay {
  const DietPlanDay(this.number, [this.meals = const []]);

  static const count = 15;
  static const maxMeals = 12;

  static List<DietPlanDay> fromJson(Object? value) => [
    for (final day in value as List)
      DietPlanDay(day['day'] as int, [
        for (final meal in day['meals'] as List)
          DietPlanMeal.fromJson(Map<String, dynamic>.from(meal as Map)),
      ]),
  ];

  final int number;
  final List<DietPlanMeal> meals;

  Map<String, Object> toJson() => {
    'day': number,
    'meals': meals.map((meal) => meal.toJson()).toList(),
  };
}
