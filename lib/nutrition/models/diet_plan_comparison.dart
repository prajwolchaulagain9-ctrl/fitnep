enum DietPlanChangeKind { added, removed, changed, unchanged }

extension DietPlanChangeKindLabel on DietPlanChangeKind {
  String get label => switch (this) {
    DietPlanChangeKind.added => 'Added',
    DietPlanChangeKind.removed => 'Removed',
    DietPlanChangeKind.changed => 'Modified',
    DietPlanChangeKind.unchanged => 'Unchanged',
  };
}

enum DietPlanChangeCategory {
  plan,
  meal,
  mealTime,
  food,
  portion,
  nutrition,
  catalogFood,
}

extension DietPlanChangeCategoryLabel on DietPlanChangeCategory {
  String get label => switch (this) {
    DietPlanChangeCategory.plan => 'Plan details',
    DietPlanChangeCategory.meal => 'Meal',
    DietPlanChangeCategory.mealTime => 'Meal time',
    DietPlanChangeCategory.food => 'Food item',
    DietPlanChangeCategory.portion => 'Portion',
    DietPlanChangeCategory.nutrition => 'Nutrition',
    DietPlanChangeCategory.catalogFood => 'Food item',
  };
}

class DietPlanChange {
  const DietPlanChange(
    this.label, {
    this.before,
    this.after,
    this.category = DietPlanChangeCategory.plan,
  }) : _unchanged = false;

  const DietPlanChange.unchanged(
    this.label, {
    this.after,
    this.category = DietPlanChangeCategory.meal,
  }) : before = null,
       _unchanged = true;

  final String label;
  final String? before;
  final String? after;
  final DietPlanChangeCategory category;
  final bool _unchanged;

  DietPlanChangeKind get kind => _unchanged
      ? DietPlanChangeKind.unchanged
      : before == null
      ? DietPlanChangeKind.added
      : after == null
      ? DietPlanChangeKind.removed
      : DietPlanChangeKind.changed;

  String get statusLabel => kind.label;
}

class DietPlanComparison {
  const DietPlanComparison({required this.changes, required this.unchanged});

  final List<DietPlanChange> changes;
  final List<DietPlanChange> unchanged;

  bool get isIdentical => changes.isEmpty;
}

List<DietPlanChange> compareDietPlanVersions(
  Map<String, dynamic> older,
  Map<String, dynamic> newer,
) => compareDietPlanVersionsDetailed(older, newer).changes;

DietPlanComparison compareDietPlanVersionsDetailed(
  Map<String, dynamic> older,
  Map<String, dynamic> newer,
) {
  _assertComparablePlans(older, newer);
  final changes = <DietPlanChange>[];
  final unchanged = <DietPlanChange>[];
  void compare(
    String label,
    String? before,
    String? after, {
    DietPlanChangeCategory category = DietPlanChangeCategory.plan,
  }) {
    if (before != after) {
      changes.add(
        DietPlanChange(label, before: before, after: after, category: category),
      );
    }
  }

  const planFields = {
    'title': 'Plan title',
    'dietitian_name': 'Plan dietitian',
    'return_reason': 'Changes requested',
  };
  for (final field in planFields.entries) {
    compare(field.value, _text(older[field.key]), _text(newer[field.key]));
  }

  _compareDescriptions(
    _parseDescription(older['description']),
    _parseDescription(newer['description']),
    changes,
    unchanged,
  );
  _compareMealEntries(
    _mealEntriesFor(older),
    _mealEntriesFor(newer),
    changes,
    unchanged,
  );
  _compareCatalogFoods(older, newer, changes, unchanged);
  return DietPlanComparison(changes: changes, unchanged: unchanged);
}

void _assertComparablePlans(
  Map<String, dynamic> older,
  Map<String, dynamic> newer,
) {
  for (final key in const ['plan_id', 'client_id', 'id']) {
    final first = _text(older[key]);
    final second = _text(newer[key]);
    if (first != null && second != null && first != second) {
      throw ArgumentError(
        'Plan versions must belong to the same plan and client.',
      );
    }
  }
}

class _Meal {
  _Meal(this.label, this.details);

  final String label;
  final String? details;
  final items = <String>[];
}

final _mealHeading = RegExp(
  '^(?:[-*\\u2022]\\s+)?([^:()]+?)(?:\\s*\\(([^()]*)\\))?\\s*:\\s*(.*)\$',
);
final _bullet = RegExp('^[-*\\u2022]\\s+');
final _itemSeparator = RegExp(
  r'(?:\s*[,;]\s*(?:and\s+)?|\s+and\s+)(?![^()]*\))',
  caseSensitive: false,
);

({Map<(String, int), _Meal> meals, String notes}) _parseDescription(
  Object? description,
) {
  final meals = <(String, int), _Meal>{};
  final occurrences = <String, int>{};
  final notes = <String>[];
  _Meal? meal;
  for (final raw in (_text(description) ?? '').split('\n')) {
    final line = raw.trim();
    final heading = _mealHeading.firstMatch(line);
    String? items;
    if (heading != null) {
      final label = heading[1]!.trim();
      final key = _normalize(label);
      final index = occurrences.update(
        key,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      meal = meals[(key, index)] = _Meal(label, _text(heading[2]));
      items = heading[3];
    } else if (meal != null && _bullet.hasMatch(line)) {
      items = line.replaceFirst(_bullet, '');
    } else {
      meal = null;
      notes.add(line);
    }
    if (items != null && meal != null) {
      meal.items.addAll(
        items
            .split(_itemSeparator)
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty),
      );
    }
  }
  return (meals: meals, notes: notes.join('\n'));
}

void _compareDescriptions(
  ({Map<(String, int), _Meal> meals, String notes}) older,
  ({Map<(String, int), _Meal> meals, String notes}) newer,
  List<DietPlanChange> changes,
  List<DietPlanChange> unchanged,
) {
  final oldNotes = _text(older.notes);
  final newNotes = _text(newer.notes);
  if (oldNotes != newNotes) {
    changes.add(
      DietPlanChange('Plan notes', before: oldNotes, after: newNotes),
    );
  }
  for (final key in {...older.meals.keys, ...newer.meals.keys}) {
    final oldMeal = older.meals[key];
    final newMeal = newer.meals[key];
    final label = newMeal?.label ?? oldMeal!.label;
    final changesBefore = changes.length;
    if (oldMeal != null && newMeal != null) {
      final oldDetails = oldMeal.details ?? 'Not specified';
      final newDetails = newMeal.details ?? 'Not specified';
      if (oldDetails != newDetails) {
        changes.add(
          DietPlanChange(
            '$label details',
            before: oldDetails,
            after: newDetails,
            category: DietPlanChangeCategory.mealTime,
          ),
        );
      }
    }
    _compareMealItems(
      label,
      [...?oldMeal?.items],
      [...?newMeal?.items],
      changes,
    );
    if (oldMeal != null && newMeal != null && changes.length == changesBefore) {
      final items = [...newMeal.items];
      unchanged.add(
        DietPlanChange.unchanged(
          label,
          after: items.isEmpty
              ? newMeal.details ?? 'Unchanged meal'
              : items.join(', '),
          category: DietPlanChangeCategory.meal,
        ),
      );
    }
  }
}

void _compareMealItems(
  String label,
  List<String> before,
  List<String> after,
  List<DietPlanChange> changes,
) {
  before.removeWhere((item) {
    final match = after.indexWhere(
      (other) => _normalize(item) == _normalize(other),
    );
    if (match == -1) return false;
    after.removeAt(match);
    return true;
  });
  for (final item in List.of(before)) {
    final name = _itemName(item);
    if (name.isEmpty ||
        before.where((other) => _itemName(other) == name).length != 1) {
      continue;
    }
    final matches = after.where((other) => _itemName(other) == name);
    if (matches.length != 1) continue;
    final replacement = matches.single;
    changes.add(
      DietPlanChange(
        label,
        before: item,
        after: replacement,
        category: _classifyTextChange(item, replacement),
      ),
    );
    before.remove(item);
    after.remove(replacement);
  }
  if (before.length == 1 && after.length == 1) {
    changes.add(
      DietPlanChange(
        label,
        before: before.single,
        after: after.single,
        category: _classifyTextChange(before.single, after.single),
      ),
    );
    return;
  }
  changes.addAll([
    for (final item in before)
      DietPlanChange(
        label,
        before: item,
        category: DietPlanChangeCategory.food,
      ),
    for (final item in after)
      DietPlanChange(label, after: item, category: DietPlanChangeCategory.food),
  ]);
}

DietPlanChangeCategory _classifyTextChange(String before, String after) {
  final nutrition = RegExp(
    r'\b(?:kcal|calories?|protein|carb(?:ohydrate)?s?|fat)\b',
    caseSensitive: false,
  );
  if (nutrition.hasMatch(before) || nutrition.hasMatch(after)) {
    return DietPlanChangeCategory.nutrition;
  }
  final portion = RegExp(
    r'\b\d+(?:[./]\d+)?\s*(?:kg|g|mg|ml|l|cups?|tbsp|tsp|servings?)\b',
    caseSensitive: false,
  );
  if (portion.hasMatch(before) && portion.hasMatch(after)) {
    return DietPlanChangeCategory.portion;
  }
  return DietPlanChangeCategory.food;
}

class _FoodItem {
  const _FoodItem({
    required this.identity,
    required this.name,
    required this.portion,
    this.nutrition,
  });

  final String identity;
  final String name;
  final String portion;
  final String? nutrition;

  String get summary => nutrition == null
      ? '$name \u00b7 $portion'
      : '$name \u00b7 $portion\n$nutrition';
}

class _MealEntry {
  const _MealEntry({
    required this.key,
    required this.label,
    required this.foods,
    this.time,
    this.note,
    this.compareFoodDetails = true,
  });

  final String key;
  final String label;
  final String? time;
  final String? note;
  final List<_FoodItem> foods;
  final bool compareFoodDetails;
}

List<_MealEntry> _mealEntriesFor(Map<String, dynamic> plan) {
  if (plan['days'] case final List days when days.isNotEmpty) {
    final structured = _extractDayMeals(days);
    if (structured.isNotEmpty) return structured;
  }
  if (plan['meal_days'] case final List days when days.isNotEmpty) {
    final catalogue = _extractCatalogueMeals(days, plan);
    if (catalogue.isNotEmpty) return catalogue;
  }
  return _extractFlatMealEntries(plan);
}

List<_MealEntry> _extractDayMeals(List rawDays) {
  final meals = <_MealEntry>[];
  final occurrences = <String, int>{};
  for (var dayIndex = 0; dayIndex < rawDays.length; dayIndex++) {
    final rawDay = rawDays[dayIndex];
    if (rawDay is! Map) continue;
    final rawNumber = rawDay['day'];
    final dayNumber = rawNumber is int && rawNumber > 0
        ? rawNumber
        : dayIndex + 1;
    final rawMeals = rawDay['meals'];
    if (rawMeals is! List) continue;
    for (var mealIndex = 0; mealIndex < rawMeals.length; mealIndex++) {
      final rawMeal = rawMeals[mealIndex];
      if (rawMeal is! Map) continue;
      final title =
          _text(rawMeal['title']) ??
          _friendlyMealType(_text(rawMeal['type']) ?? 'Meal ${mealIndex + 1}');
      final keyBase = 'day:$dayNumber|meal:${_normalize(title)}';
      final occurrence = occurrences.update(
        keyBase,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      final rawFoods = rawMeal['items'] is List
          ? rawMeal['items']
          : rawMeal['foods'];
      final foods = rawFoods is List
          ? rawFoods
                .whereType<Map>()
                .map((food) => _foodFromMap(food))
                .toList(growable: false)
          : const <_FoodItem>[];
      meals.add(
        _MealEntry(
          key: '$keyBase#$occurrence',
          label: 'Day $dayNumber \u00b7 $title',
          time: _text(rawMeal['time']),
          note: _text(rawMeal['note']) ?? _text(rawMeal['notes']),
          foods: foods,
        ),
      );
    }
  }
  return meals;
}

List<_MealEntry> _extractCatalogueMeals(
  List rawDays,
  Map<String, dynamic> plan,
) {
  final catalog = <String, Map>{};
  for (final food in (plan['foods'] as List? ?? []).whereType<Map>()) {
    final id = _text(food['id']);
    if (id != null) catalog[id] = food;
  }
  final meals = <_MealEntry>[];
  for (var dayIndex = 0; dayIndex < rawDays.length; dayIndex++) {
    final rawDay = rawDays[dayIndex];
    if (rawDay is! Map) continue;
    final rawMeals = rawDay['meals'];
    if (rawMeals is! List) continue;
    for (var mealIndex = 0; mealIndex < rawMeals.length; mealIndex++) {
      final rawMeal = rawMeals[mealIndex];
      if (rawMeal is! Map) continue;
      final rawIds = rawMeal['food_ids'];
      final foods = <_FoodItem>[];
      if (rawIds is List) {
        for (final rawId in rawIds) {
          if (rawId is! String || rawId.trim().isEmpty) continue;
          final source = catalog[rawId] ?? {'id': rawId, 'name': rawId};
          foods.add(_foodFromMap(source, fallbackId: rawId));
        }
      }
      final title = _text(rawMeal['title']) ?? 'Meal ${mealIndex + 1}';
      meals.add(
        _MealEntry(
          key: 'day:${dayIndex + 1}|slot:${mealIndex + 1}',
          label: 'Day ${dayIndex + 1} \u00b7 $title',
          time: _text(rawMeal['time']),
          note: _text(rawMeal['note']) ?? _text(rawMeal['notes']),
          foods: foods,
          compareFoodDetails: false,
        ),
      );
    }
  }
  return meals;
}

List<_MealEntry> _extractFlatMealEntries(Map<String, dynamic> plan) {
  final rawItems = plan['food_items'];
  if (rawItems is! List || rawItems.isEmpty) return const [];
  final grouped = <String, List<_FoodItem>>{};
  final labels = <String, String>{};
  final sortKeys = <String, (int, int)>{};
  for (final rawItem in rawItems.whereType<Map>()) {
    final slot = rawItem['slot'];
    var groupKey = 'all';
    var label = 'Foods';
    var day = 1;
    var mealOrder = 0;
    if (slot is Map && slot['day'] is int) {
      day = slot['day'] as int;
      final meal = _friendlyMealType(
        slot['meal'] is String ? slot['meal'] as String : 'Meal',
      );
      groupKey = 'day:$day|meal:$meal';
      label = 'Day $day \u00b7 $meal';
      mealOrder = _mealOrder(slot['meal'] as String?);
    }
    grouped.putIfAbsent(groupKey, () => []).add(_foodFromMap(rawItem));
    labels[groupKey] = label;
    sortKeys[groupKey] = (day, mealOrder);
  }
  final entries = grouped.entries.toList()
    ..sort((first, second) {
      final firstSort = sortKeys[first.key]!;
      final secondSort = sortKeys[second.key]!;
      final day = firstSort.$1.compareTo(secondSort.$1);
      return day != 0 ? day : firstSort.$2.compareTo(secondSort.$2);
    });
  return [
    for (final entry in entries)
      _MealEntry(key: entry.key, label: labels[entry.key]!, foods: entry.value),
  ];
}

void _compareMealEntries(
  List<_MealEntry> older,
  List<_MealEntry> newer,
  List<DietPlanChange> changes,
  List<DietPlanChange> unchanged,
) {
  if (older.isEmpty && newer.isEmpty) return;
  final oldByKey = {for (final meal in older) meal.key: meal};
  final newByKey = {for (final meal in newer) meal.key: meal};
  final orderedKeys = <String>[
    for (final meal in older) meal.key,
    for (final meal in newer)
      if (!oldByKey.containsKey(meal.key)) meal.key,
  ];
  for (final key in orderedKeys) {
    final before = oldByKey[key];
    final after = newByKey[key];
    if (before == null) {
      changes.add(
        DietPlanChange(
          after!.label,
          after: _describeMeal(after),
          category: DietPlanChangeCategory.meal,
        ),
      );
      continue;
    }
    if (after == null) {
      changes.add(
        DietPlanChange(
          before.label,
          before: _describeMeal(before),
          category: DietPlanChangeCategory.meal,
        ),
      );
      continue;
    }
    final mealChangesBefore = changes.length;
    if (before.time != after.time) {
      changes.add(
        DietPlanChange(
          '${after.label} \u00b7 Meal time',
          before: before.time ?? 'Not set',
          after: after.time ?? 'Not set',
          category: DietPlanChangeCategory.mealTime,
        ),
      );
    }
    if (before.note != after.note) {
      changes.add(
        DietPlanChange(
          '${after.label} \u00b7 Meal note',
          before: before.note ?? 'None',
          after: after.note ?? 'None',
          category: DietPlanChangeCategory.meal,
        ),
      );
    }
    final matchedNew = List<bool>.filled(after.foods.length, false);
    final unchangedFoods = <_FoodItem>[];
    for (final oldFood in before.foods) {
      var match = -1;
      for (var index = 0; index < after.foods.length; index++) {
        if (matchedNew[index]) continue;
        if (after.foods[index].identity != oldFood.identity) continue;
        match = index;
        break;
      }
      if (match == -1) {
        changes.add(
          DietPlanChange(
            '${before.label} \u00b7 ${oldFood.name}',
            before: oldFood.summary,
            category: DietPlanChangeCategory.food,
          ),
        );
        continue;
      }
      matchedNew[match] = true;
      final newFood = after.foods[match];
      final foodChangesBefore = changes.length;
      if (after.compareFoodDetails) {
        if (oldFood.name != newFood.name) {
          changes.add(
            DietPlanChange(
              '${after.label} \u00b7 ${newFood.name}',
              before: oldFood.name,
              after: newFood.name,
              category: DietPlanChangeCategory.food,
            ),
          );
        }
        if (oldFood.portion != newFood.portion) {
          changes.add(
            DietPlanChange(
              '${after.label} \u00b7 ${newFood.name} \u00b7 Portion',
              before: oldFood.portion,
              after: newFood.portion,
              category: DietPlanChangeCategory.portion,
            ),
          );
        }
        if (oldFood.nutrition != newFood.nutrition) {
          changes.add(
            DietPlanChange(
              '${after.label} \u00b7 ${newFood.name} \u00b7 Nutrition',
              before: oldFood.nutrition ?? 'Not recorded',
              after: newFood.nutrition ?? 'Not recorded',
              category: DietPlanChangeCategory.nutrition,
            ),
          );
        }
      }
      if (changes.length == foodChangesBefore) unchangedFoods.add(newFood);
    }
    for (var index = 0; index < after.foods.length; index++) {
      if (matchedNew[index]) continue;
      final newFood = after.foods[index];
      changes.add(
        DietPlanChange(
          '${after.label} \u00b7 ${newFood.name}',
          after: newFood.summary,
          category: DietPlanChangeCategory.food,
        ),
      );
    }
    if (changes.length == mealChangesBefore) {
      unchanged.add(
        DietPlanChange.unchanged(
          after.label,
          after: _describeMeal(after),
          category: DietPlanChangeCategory.meal,
        ),
      );
    } else {
      for (final food in unchangedFoods) {
        unchanged.add(
          DietPlanChange.unchanged(
            '${after.label} \u00b7 ${food.name}',
            after: food.summary,
            category: DietPlanChangeCategory.food,
          ),
        );
      }
    }
  }
}

String _describeMeal(_MealEntry meal) {
  final lines = <String>[
    if (meal.time != null) 'Time: ${meal.time}',
    if (meal.note != null) 'Note: ${meal.note}',
    for (final food in meal.foods) '${food.name} \u00b7 ${food.portion}',
  ];
  return lines.isEmpty ? 'No foods specified' : lines.join('\n');
}

_FoodItem _foodFromMap(Map food, {String? fallbackId}) {
  final foodId =
      _text(food['food_id']) ?? _text(food['id']) ?? _text(fallbackId);
  final name = _text(food['name']) ?? foodId ?? 'Food';
  return _FoodItem(
    identity: foodId != null ? 'id:$foodId' : 'name:${_normalize(name)}',
    name: name,
    portion: _portionOf(food),
    nutrition: _nutritionOf(food),
  );
}

String _portionOf(Map food) {
  final amountText = _text(food['amount_text']);
  if (amountText != null) return amountText;
  final amount = food['amount'];
  if (amount != null) {
    final unit = _text(food['unit']);
    return unit == null
        ? _formatNumber(amount)
        : '${_formatNumber(amount)} $unit';
  }
  for (final key in const ['portion', 'quantity', 'serving', 'serving_size']) {
    final value = food[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is num) return _formatNumber(value);
  }
  return 'Portion not specified';
}

String? _nutritionOf(Map food) {
  final values = <String, String>{};
  void put(String label, Object? value) {
    if (value == null) return;
    if (value is num && !value.isFinite) return;
    final text = value is num ? _formatNumber(value) : _text(value);
    if (text == null) return;
    values[label] = text;
  }

  final reference = food['nutrition'];
  final consumed = <String>{};
  if (reference is Map) {
    put('Reference portion', reference['standard_portion_size']);
    put('Calories', reference['calories_kcal'] ?? reference['calories']);
    put('Protein', reference['protein_g'] ?? reference['protein']);
    put('Carbs', reference['carbohydrates_g'] ?? reference['carbs']);
    put('Fat', reference['fat_g'] ?? reference['fat']);
    consumed.addAll(const {
      'standard_portion_size',
      'calories_kcal',
      'calories',
      'protein_g',
      'protein',
      'carbohydrates_g',
      'carbs',
      'fat_g',
      'fat',
    });
    for (final entry in reference.entries) {
      final key = entry.key;
      if (key is! String || consumed.contains(key)) continue;
      if (entry.value is num || entry.value is String) {
        put(_prettyKey(key), entry.value);
      }
    }
  }
  const fallbackKeys = [
    'calories_kcal',
    'calories',
    'kcal',
    'protein_g',
    'protein',
    'carbohydrates_g',
    'carbohydrates',
    'carbs',
    'fat_g',
    'fat',
    'fiber',
    'sugar',
    'sodium',
  ];
  for (final key in fallbackKeys) {
    if (reference is Map && reference.containsKey(key)) continue;
    if (!food.containsKey(key)) continue;
    put(_prettyNutritionKey(key), food[key]);
  }
  if (values.isEmpty) return null;
  return values.entries
      .map((entry) => '${entry.key}: ${entry.value}')
      .join(' \u00b7 ');
}

String _prettyNutritionKey(String key) => switch (key) {
  'calories_kcal' || 'calories' || 'kcal' => 'Calories',
  'protein_g' || 'protein' => 'Protein',
  'carbohydrates_g' || 'carbohydrates' || 'carbs' => 'Carbs',
  'fat_g' || 'fat' => 'Fat',
  _ => _prettyKey(key),
};

String _prettyKey(String key) {
  final spaced = key.replaceAll('_', ' ').trim();
  if (spaced.isEmpty) return key;
  return '${spaced[0].toUpperCase()}${spaced.substring(1)}';
}

String _friendlyMealType(String raw) {
  final value = raw.trim();
  return switch (value) {
    '' => 'Meal',
    'early_morning' => 'Early Morning',
    'breakfast' => 'Breakfast',
    'lunch' => 'Lunch',
    'snack' => 'Snack',
    'dinner' => 'Dinner',
    _ when value.contains(' ') => value,
    _ => '${value[0].toUpperCase()}${value.substring(1).replaceAll('_', ' ')}',
  };
}

int _mealOrder(String? meal) => switch (meal) {
  'early_morning' => 0,
  'breakfast' => 1,
  'lunch' => 2,
  'snack' => 3,
  'dinner' => 4,
  _ => 5,
};

String _formatNumber(Object? value) {
  if (value is num) {
    if (!value.isFinite) return value.toString();
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toString();
  }
  return value.toString();
}

void _compareCatalogFoods(
  Map<String, dynamic> older,
  Map<String, dynamic> newer,
  List<DietPlanChange> changes,
  List<DietPlanChange> unchanged,
) {
  final oldFoods = _catalogFoods(older);
  final newFoods = _catalogFoods(newer);
  for (final id in {...oldFoods.keys, ...newFoods.keys}) {
    final before = oldFoods[id];
    final after = newFoods[id];
    final name = (after ?? before!)['name'] ?? 'Food';
    final beforeText = before == null ? null : _describeFood(before);
    final afterText = after == null ? null : _describeFood(after);
    if (before != null && after != null && beforeText == afterText) {
      unchanged.add(
        DietPlanChange.unchanged(
          'Catalog food: $name',
          after: afterText,
          category: DietPlanChangeCategory.catalogFood,
        ),
      );
      continue;
    }
    changes.add(
      DietPlanChange(
        'Catalog food: $name',
        before: beforeText,
        after: afterText,
        category: _catalogChangeCategory(before, after),
      ),
    );
  }
}

DietPlanChangeCategory _catalogChangeCategory(Map? before, Map? after) {
  if (before == null || after == null) {
    return DietPlanChangeCategory.food;
  }
  bool differs(Set<String> keys) =>
      keys.any((key) => before[key]?.toString() != after[key]?.toString());
  const portionKeys = {
    'quantity',
    'portion',
    'amount',
    'amount_text',
    'unit',
    'serving',
    'serving_size',
  };
  const nutritionKeys = {
    'calories',
    'calories_kcal',
    'kcal',
    'protein',
    'protein_g',
    'carbs',
    'carbohydrates',
    'carbohydrates_g',
    'fat',
    'fat_g',
    'fiber',
    'sugar',
    'sodium',
  };
  if (differs(portionKeys)) return DietPlanChangeCategory.portion;
  if (differs(nutritionKeys)) return DietPlanChangeCategory.nutrition;
  return DietPlanChangeCategory.catalogFood;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String _normalize(String value) => value
    .trim()
    .toLowerCase()
    .replaceFirst(RegExp(r'[.!]$'), '')
    .replaceAll(RegExp(r'\s+'), ' ');

String _itemName(String item) => _normalize(item)
    .replaceAll(RegExp(r'\([^()]*\d[^()]*\)'), ' ')
    .replaceAll(
      RegExp(
        r'\b\d+(?:[./]\d+)?\s*(?:kcal|calories?|kg|g|mg|ml|l|cups?|tbsp|tsp|servings?)\b',
      ),
      ' ',
    )
    .replaceFirst(RegExp(r'^\d+(?:[./]\d+)?\s+'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Map<String, Map> _catalogFoods(Map<String, dynamic> plan) => {
  for (final food in (plan['foods'] as List? ?? []).whereType<Map>())
    if (food['id'] case final String id) id: food,
};

String _describeFood(Map food) => [
  food['name'] ?? 'Food',
  _describeFields(food, skip: const {'id', 'name'}, separator: '\n'),
].where((line) => line.toString().isNotEmpty).join('\n');

String _describeFields(
  Map fields, {
  Set<String> skip = const {},
  String separator = ' \u00b7 ',
}) {
  final keys =
      fields.keys
          .whereType<String>()
          .where(
            (key) =>
                key.isNotEmpty && !skip.contains(key) && fields[key] != null,
          )
          .toList()
        ..sort();
  return keys
      .map((key) {
        final value = fields[key];
        final text = switch (value) {
          Map() => _describeFields(value, skip: const {'dietitian_id'}),
          List() => value.join(', '),
          _ => value.toString(),
        };
        return '${key[0].toUpperCase()}${key.substring(1).replaceAll('_', ' ')}: $text';
      })
      .join(separator);
}
