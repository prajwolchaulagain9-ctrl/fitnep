enum DietMealType {
  breakfast('Breakfast'),
  lunch('Lunch'),
  dinner('Dinner'),
  snack('Snack');

  const DietMealType(this.label);

  final String label;
}

class DietPlanFood {
  const DietPlanFood({required this.name, required this.portion});

  factory DietPlanFood.fromJson(Map<String, dynamic> json) => DietPlanFood(
    name: json['name'] as String,
    portion: json['portion'] as String,
  );

  final String name;
  final String portion;

  Map<String, Object> toJson() => {'name': name, 'portion': portion};
}

class DietPlanMeal {
  const DietPlanMeal({
    required this.type,
    required this.time,
    required this.foods,
    required this.notes,
  });

  static const maxFoods = 12;

  factory DietPlanMeal.fromJson(Map<String, dynamic> json) => DietPlanMeal(
    type: DietMealType.values.byName(json['type'] as String),
    time: json['time'] as String,
    foods: [
      for (final food in json['foods'] as List)
        DietPlanFood.fromJson(Map<String, dynamic>.from(food as Map)),
    ],
    notes: json['notes'] as String? ?? '',
  );

  final DietMealType type;
  final String time;
  final List<DietPlanFood> foods;
  final String notes;

  Map<String, Object> toJson() => {
    'type': type.name,
    'time': time,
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
