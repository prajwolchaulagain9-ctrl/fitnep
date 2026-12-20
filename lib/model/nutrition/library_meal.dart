import 'diet_plan_day.dart' show DietPlanMeal;
import 'diet_plan_food.dart' show DietPlanFood;

/// Meal types a dietitian can file a saved meal under (US21).
enum LibraryMealType {
  earlyMorning('early_morning', 'Early morning'),
  breakfast('breakfast', 'Breakfast'),
  lunch('lunch', 'Lunch'),
  snack('snack', 'Snack'),
  dinner('dinner', 'Dinner'),
  other('other', 'Other');

  const LibraryMealType(this.apiName, this.label);

  final String apiName;
  final String label;

  /// The type a plan meal most likely is, from its name; [other] if unsure.
  static LibraryMealType fromMealName(String name) {
    final text = name.toLowerCase();
    if (text.contains('early morning')) return earlyMorning;
    for (final type in [breakfast, lunch, snack, dinner]) {
      if (text.contains(type.apiName)) return type;
    }
    return other;
  }

  static LibraryMealType parse(Object? value) {
    for (final type in values) {
      if (type.apiName == value) return type;
    }
    throw const FormatException('Invalid meal type.');
  }
}

enum LibraryMealStatus {
  active('active', 'Active'),
  archived('archived', 'Archived');

  const LibraryMealStatus(this.apiName, this.label);

  final String apiName;
  final String label;

  static LibraryMealStatus parse(Object? value) {
    for (final status in values) {
      if (status.apiName == value) return status;
    }
    throw const FormatException('Invalid meal status.');
  }
}

/// A reusable meal from the signed-in dietitian's own library. It holds meal
/// content only: no client, plan or health information.
class LibraryMeal {
  const LibraryMeal({
    required this.id,
    required this.title,
    required this.mealType,
    required this.foods,
    required this.status,
    required this.revision,
    this.note,
    this.createdAt,
    this.updatedAt,
    this.archivedAt,
  });

  static const maxTitleLength = 60;
  static const maxNoteLength = 200;
  static const maxFoods = 50;

  final String id;
  final String title;
  final String? note;
  final LibraryMealType mealType;
  final List<DietPlanFood> foods;
  final LibraryMealStatus status;
  final int revision;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;

  bool get isArchived => status == LibraryMealStatus.archived;

  /// A new plan meal copied from this saved meal (never a live link).
  ///
  /// [planFoods] are the foods the plan already holds, by ID. When the plan
  /// saves, the server keeps a plan's own food details (name, unit,
  /// nutrition), so the copy shows those too. A numeric amount for a food the
  /// plan measures in another unit would change meaning, so that throws
  /// [LibraryMealUnitConflict] instead.
  DietPlanMeal toPlanMeal({Map<String, DietPlanFood> planFoods = const {}}) {
    final copied = <DietPlanFood>[];
    for (final food in foods) {
      final saved = planFoods[food.foodId];
      if (saved != null && saved.unit != food.unit && food.amount != null) {
        throw LibraryMealUnitConflict(
          foodName: food.name,
          planUnit: saved.unit,
          mealUnit: food.unit,
        );
      }
      final source =
          saved != null && (saved.nutrition != null || saved.unit != food.unit)
          ? saved
          : food;
      copied.add(
        DietPlanFood(
          foodId: food.foodId,
          name: source.name,
          unit: source.unit,
          amount: food.amount,
          amountText: food.amountText,
          nutrition: source.nutrition,
          allergenTags: source.allergenTags,
        ),
      );
    }
    return DietPlanMeal(
      title: title,
      note: note,
      foods: List.unmodifiable(copied),
    );
  }

  /// Whether [draft] has this meal's name (ignoring case) and the same foods
  /// and quantities in the same order.
  bool hasSameContent(LibraryMealDraft draft) {
    if (title.trim().toLowerCase() != draft.title.trim().toLowerCase() ||
        foods.length != draft.foods.length) {
      return false;
    }
    for (final (index, food) in foods.indexed) {
      final other = draft.foods[index];
      if (food.foodId != other.foodId ||
          food.amount != other.amount ||
          food.amountText != other.amountText) {
        return false;
      }
    }
    return true;
  }

  factory LibraryMeal.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final note = json['note'];
    final revision = json['revision'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Invalid saved meal ID.');
    }
    if (title is! String || title.trim().isEmpty) {
      throw const FormatException('Invalid saved meal name.');
    }
    if (note != null && note is! String) {
      throw const FormatException('Invalid saved meal note.');
    }
    if (revision is! int || revision < 1) {
      throw const FormatException('Invalid saved meal revision.');
    }
    final trimmedNote = (note as String?)?.trim();
    return LibraryMeal(
      id: id,
      title: title.trim(),
      note: trimmedNote == null || trimmedNote.isEmpty ? null : trimmedNote,
      mealType: LibraryMealType.parse(json['meal_type']),
      foods: List.unmodifiable(DietPlanFood.readList(json['items'])),
      status: LibraryMealStatus.parse(json['status']),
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

/// The content a dietitian saves; only meal fields are ever sent.
class LibraryMealDraft {
  const LibraryMealDraft({
    required this.title,
    required this.mealType,
    required this.foods,
    this.note,
  });

  /// Meal content copied from a plan meal: name, note, a guessed type and
  /// each food's ID and quantity. Plan-only details (schedule slots,
  /// nutrition refresh flags, preparation notes) and manually added foods
  /// are left out: the library holds catalogue and custom foods only.
  /// Nothing about the client is part of a plan meal.
  factory LibraryMealDraft.fromPlanMeal(DietPlanMeal meal) => LibraryMealDraft(
    title: meal.title,
    note: meal.note,
    mealType: LibraryMealType.fromMealName(meal.title),
    foods: List.unmodifiable([
      for (final food in meal.foods)
        if (!food.isManual)
          DietPlanFood(
            foodId: food.foodId,
            name: food.name,
            unit: food.unit,
            amount: food.amount,
            amountText: food.amountText,
            nutrition: food.nutrition,
            allergenTags: food.allergenTags,
          ),
    ]),
  );

  final String title;
  final String? note;
  final LibraryMealType mealType;
  final List<DietPlanFood> foods;

  Map<String, dynamic> toJson() {
    final text = note?.trim() ?? '';
    return {
      'title': title.trim(),
      if (text.isNotEmpty) 'note': text,
      'meal_type': mealType.apiName,
      'items': [for (final food in foods) food.toSelection()],
    };
  }
}

/// One page of the library: the meals for the chosen filter plus the
/// dietitian's overall counts and limits.
class LibraryMealList {
  const LibraryMealList({
    required this.meals,
    required this.activeCount,
    required this.archivedCount,
    required this.activeMax,
    required this.archivedMax,
  });

  final List<LibraryMeal> meals;
  final int activeCount;
  final int archivedCount;
  final int activeMax;
  final int archivedMax;

  bool get activeFull => activeCount >= activeMax;
  bool get archiveFull => archivedCount >= archivedMax;

  factory LibraryMealList.fromJson(Map<String, dynamic> json) {
    final meals = json['meals'];
    final counts = json['counts'];
    final limits = json['limits'];
    if (meals is! List || counts is! Map || limits is! Map) {
      throw const FormatException('Invalid meal library.');
    }
    int count(Object? value) {
      if (value is! int || value < 0) {
        throw const FormatException('Invalid meal library count.');
      }
      return value;
    }

    return LibraryMealList(
      meals: List.unmodifiable(
        meals.map((meal) {
          if (meal is! Map) throw const FormatException('Invalid saved meal.');
          return LibraryMeal.fromJson(Map<String, dynamic>.from(meal));
        }),
      ),
      activeCount: count(counts['active']),
      archivedCount: count(counts['archived']),
      activeMax: count(limits['active_max']),
      archivedMax: count(limits['archived_max']),
    );
  }
}

/// A saved meal measures a food in a different unit from the plan.
class LibraryMealUnitConflict implements Exception {
  const LibraryMealUnitConflict({
    required this.foodName,
    required this.planUnit,
    required this.mealUnit,
  });

  final String foodName;
  final String planUnit;
  final String mealUnit;
}
