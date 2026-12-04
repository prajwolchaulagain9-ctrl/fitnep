enum DietPlanChangeKind { added, removed, changed }

class DietPlanChange {
  const DietPlanChange(this.label, {this.before, this.after});

  final String label;
  final String? before;
  final String? after;

  DietPlanChangeKind get kind => before == null
      ? DietPlanChangeKind.added
      : after == null
      ? DietPlanChangeKind.removed
      : DietPlanChangeKind.changed;
}

List<DietPlanChange> compareDietPlanVersions(
  Map<String, dynamic> older,
  Map<String, dynamic> newer,
) {
  final changes = <DietPlanChange>[];
  void compare(String label, String? before, String? after) {
    if (before != after) {
      changes.add(DietPlanChange(label, before: before, after: after));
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

  final oldText = _parseDescription(older['description']);
  final newText = _parseDescription(newer['description']);
  compare('Plan notes', _text(oldText.notes), _text(newText.notes));
  for (final key in {...oldText.meals.keys, ...newText.meals.keys}) {
    final oldMeal = oldText.meals[key];
    final newMeal = newText.meals[key];
    final label = newMeal?.label ?? oldMeal!.label;
    if (oldMeal != null && newMeal != null) {
      compare(
        '$label details',
        oldMeal.details ?? 'Not specified',
        newMeal.details ?? 'Not specified',
      );
    }
    _compareMealItems(
      label,
      [...?oldMeal?.items],
      [...?newMeal?.items],
      changes,
    );
  }

  final oldFoods = _catalogFoods(older);
  final newFoods = _catalogFoods(newer);
  for (final id in {...oldFoods.keys, ...newFoods.keys}) {
    final before = oldFoods[id];
    final after = newFoods[id];
    final name = (after ?? before!)['name'] ?? 'Food';
    compare(
      'Catalog food: $name',
      before == null ? null : _describeFood(before),
      after == null ? null : _describeFood(after),
    );
  }
  return changes;
}

class _Meal {
  _Meal(this.label, this.details);

  final String label;
  final String? details;
  final items = <String>[];
}

final _mealHeading = RegExp(
  r'^(?:[-*•]\s+)?([^:()]+?)(?:\s*\(([^()]*)\))?\s*:\s*(.*)$',
);
final _bullet = RegExp(r'^[-*•]\s+');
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
    changes.add(DietPlanChange(label, before: item, after: replacement));
    before.remove(item);
    after.remove(replacement);
  }
  if (before.length == 1 && after.length == 1) {
    changes.add(
      DietPlanChange(label, before: before.single, after: after.single),
    );
    return;
  }
  changes.addAll([
    for (final item in before) DietPlanChange(label, before: item),
    for (final item in after) DietPlanChange(label, after: item),
  ]);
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
  String separator = ' · ',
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
