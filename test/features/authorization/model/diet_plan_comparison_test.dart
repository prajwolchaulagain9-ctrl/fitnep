import 'package:fitnep/model/authorization/diet_plan_comparison.dart';
import 'package:flutter_test/flutter_test.dart';

List<DietPlanChange> _compare(String older, String newer) =>
    compareDietPlanVersions({'description': older}, {'description': newer});

void main() {
  test("Given a meal with a food added, when two plan versions are compared, then the added food is identified", () {
    final result = _compare(
      'Lunch: Rice and chicken',
      'Lunch: Rice, chicken and fruit',
    );
    final change = result.single;
    expect(change.kind, DietPlanChangeKind.added);
    expect(change.label, 'Lunch');
    expect(change.after, 'fruit');
  });

  test("Given a meal with a food removed, when two plan versions are compared, then the removed food is identified", () {
    final change = _compare('Dinner: Salad and bread', 'Dinner: Salad').single;
    expect(change.kind, DietPlanChangeKind.removed);
    expect(change.before, 'bread');
  });

  test("Given a matched meal replacement, when two plan versions are compared, then the replacement is reported once with both values", () {
    final change = _compare(
      'Breakfast: 2 boiled eggs',
      'Breakfast: Oatmeal',
    ).single;
    expect(change.kind, DietPlanChangeKind.changed);
    expect(change.before, '2 boiled eggs');
    expect(change.after, 'Oatmeal');
  });

  test(
    "Given meals with matching item names, when versions are compared, then quantities, calories, and meal time are compared",
    () {
      final changes = _compare(
        'Breakfast (8:00 AM): 2 eggs, Oats (150 kcal, 1 cup)',
        'Breakfast (9:00 AM): Oats (200 kcal, 2 cups), 3 eggs, Banana',
      );
      expect(
        changes.map((change) => (change.label, change.before, change.after)),
        [
          ('Breakfast details', '8:00 AM', '9:00 AM'),
          ('Breakfast', '2 eggs', '3 eggs'),
          ('Breakfast', 'Oats (150 kcal, 1 cup)', 'Oats (200 kcal, 2 cups)'),
          ('Breakfast', null, 'Banana'),
        ],
      );
    },
  );

  test("Given a meal with added, removed, and changed items, when versions are compared, then all three changes are reported together", () {
    final changes = _compare(
      'Breakfast: 2 boiled eggs\nLunch: Rice and chicken\nDinner: Salad and bread',
      'Breakfast: Oatmeal\nLunch: Rice, chicken and fruit\nDinner: Salad',
    );
    expect(changes.map((change) => (change.kind, change.label)), [
      (DietPlanChangeKind.changed, 'Breakfast'),
      (DietPlanChangeKind.added, 'Lunch'),
      (DietPlanChangeKind.removed, 'Dinner'),
    ]);
  });

  test("Given two versions with identical content, when they are compared, then version metadata and food order are ignored", () {
    const rice = {'id': 'rice', 'name': 'Rice'};
    const eggs = {'id': 'eggs', 'name': 'Eggs'};
    expect(
      compareDietPlanVersions(
        {
          'version': 1,
          'status': 'submitted',
          'saved_at': '2026-11-28',
          'description': 'Lunch: Rice and eggs',
          'foods': [rice, eggs],
        },
        {
          'version': 2,
          'status': 'published',
          'saved_at': '2026-11-30',
          'description': 'Lunch: eggs and rice.',
          'foods': [eggs, rice],
        },
      ),
      isEmpty,
    );
  });

  test("Given plans with different meal structures and multiline items, when they are compared, then the comparison handles them", () {
    final changes = _compare(
      'Breakfast:\n- Oatmeal\n- Banana\nDinner: Salad',
      'Breakfast: Oatmeal and Banana\nSnack: Yogurt',
    );
    expect(
      changes.map((change) => (change.label, change.before, change.after)),
      [('Dinner', 'Salad', null), ('Snack', null, 'Yogurt')],
    );
  });

  test(
    "Given catalog food details and unstructured notes, when versions are compared, then food details are checked by saved ID and notes are preserved",
    () {
      final changes = compareDietPlanVersions(
        {
          'title': 'Week one',
          'description': 'Drink water with meals.',
          'foods': [
            {
              'id': 'rice',
              'name': 'Rice',
              'quantity': '1 cup',
              'calories': 200,
            },
            {'id': 'eggs', 'name': 'Eggs'},
          ],
        },
        {
          'title': 'Week two',
          'description': 'Drink water after meals.',
          'foods': [
            {
              'id': 'rice',
              'name': 'Brown rice',
              'quantity': '2 cups',
              'calories': 400,
            },
            {'id': 'fruit', 'name': 'Fruit'},
          ],
        },
      );
      expect(changes.map((change) => change.label), [
        'Plan title',
        'Plan notes',
        'Catalog food: Brown rice',
        'Catalog food: Eggs',
        'Catalog food: Fruit',
      ]);
      final rice = changes[2];
      expect(rice.kind, DietPlanChangeKind.changed);
      expect(rice.before, 'Rice\nCalories: 200\nQuantity: 1 cup');
      expect(rice.after, 'Brown rice\nCalories: 400\nQuantity: 2 cups');
      expect(changes[3].kind, DietPlanChangeKind.removed);
      expect(changes[4].kind, DietPlanChangeKind.added);
    },
  );

  test("Given structured meals across versions, when they are compared, then meals are labeled added, removed, modified, or unchanged", () {
    expect(DietPlanChangeKind.added.label, 'Added');
    expect(DietPlanChangeKind.removed.label, 'Removed');
    expect(DietPlanChangeKind.changed.label, 'Modified');
    expect(DietPlanChangeKind.unchanged.label, 'Unchanged');

    final older = <String, dynamic>{
      'id': 'plan-1',
      'client_id': 'client-1',
      'days': [
        {
          'day': 1,
          'meals': [
            {
              'title': 'Breakfast',
              'time': '07:30',
              'items': [
                {
                  'food_id': 'oats',
                  'name': 'Oats',
                  'amount': 50,
                  'unit': 'g',
                  'nutrition': {'calories': 150, 'protein': 5},
                },
              ],
            },
            {
              'title': 'Lunch',
              'items': [
                {'food_id': 'rice', 'name': 'Rice', 'amount': 1, 'unit': 'cup'},
              ],
            },
            {
              'title': 'Snack',
              'items': [
                {
                  'food_id': 'apple',
                  'name': 'Apple',
                  'amount': 1,
                  'unit': 'piece',
                },
              ],
            },
          ],
        },
      ],
    };
    final newer = <String, dynamic>{
      'id': 'plan-1',
      'client_id': 'client-1',
      'days': [
        {
          'day': 1,
          'meals': [
            {
              'title': 'Breakfast',
              'time': '08:15',
              'items': [
                {
                  'food_id': 'oats',
                  'name': 'Oats',
                  'amount': 60,
                  'unit': 'g',
                  'nutrition': {'calories': 190, 'protein': 7},
                },
              ],
            },
            {
              'title': 'Snack',
              'items': [
                {
                  'food_id': 'apple',
                  'name': 'Apple',
                  'amount': 1,
                  'unit': 'piece',
                },
              ],
            },
            {
              'title': 'Dinner',
              'items': [
                {'food_id': 'dal', 'name': 'Dal', 'amount': 1, 'unit': 'bowl'},
              ],
            },
          ],
        },
      ],
    };

    final comparison = compareDietPlanVersionsDetailed(older, newer);

    final added = comparison.changes.singleWhere(
      (change) => change.kind == DietPlanChangeKind.added,
    );
    expect(added.label, 'Day 1 \u00b7 Dinner');
    expect(added.statusLabel, 'Added');
    expect(added.category, DietPlanChangeCategory.meal);
    expect(added.after, 'Dal \u00b7 1 bowl');

    final removed = comparison.changes.singleWhere(
      (change) => change.kind == DietPlanChangeKind.removed,
    );
    expect(removed.label, 'Day 1 \u00b7 Lunch');
    expect(removed.statusLabel, 'Removed');
    expect(removed.before, 'Rice \u00b7 1 cup');

    final mealTime = comparison.changes.singleWhere(
      (change) => change.category == DietPlanChangeCategory.mealTime,
    );
    expect(mealTime.statusLabel, 'Modified');
    expect(mealTime.label, 'Day 1 \u00b7 Breakfast \u00b7 Meal time');
    expect(mealTime.before, '07:30');
    expect(mealTime.after, '08:15');

    final portion = comparison.changes.singleWhere(
      (change) => change.category == DietPlanChangeCategory.portion,
    );
    expect(portion.statusLabel, 'Modified');
    expect(portion.label, 'Day 1 \u00b7 Breakfast \u00b7 Oats \u00b7 Portion');
    expect(portion.before, '50 g');
    expect(portion.after, '60 g');

    final nutrition = comparison.changes.singleWhere(
      (change) => change.category == DietPlanChangeCategory.nutrition,
    );
    expect(nutrition.statusLabel, 'Modified');
    expect(
      nutrition.label,
      'Day 1 \u00b7 Breakfast \u00b7 Oats \u00b7 Nutrition',
    );
    expect(nutrition.before, contains('Calories: 150'));
    expect(nutrition.before, contains('Protein: 5'));
    expect(nutrition.after, contains('Calories: 190'));
    expect(nutrition.after, contains('Protein: 7'));

    expect(comparison.unchanged.map((change) => change.label), [
      'Day 1 \u00b7 Snack',
    ]);
    expect(comparison.unchanged.single.kind, DietPlanChangeKind.unchanged);
    expect(comparison.unchanged.single.statusLabel, 'Unchanged');
  });

  test("Given versions from different plans or clients, when they are compared, then the comparison is refused", () {
    expect(
      () => compareDietPlanVersions(
        {'id': 'plan-a', 'plan_id': 'plan-a', 'client_id': 'client-a'},
        {'id': 'plan-b', 'plan_id': 'plan-b', 'client_id': 'client-a'},
      ),
      throwsArgumentError,
    );
    expect(
      () => compareDietPlanVersions(
        {'plan_id': 'plan-a', 'client_id': 'client-a'},
        {'plan_id': 'plan-a', 'client_id': 'client-b'},
      ),
      throwsArgumentError,
    );
  });
}
