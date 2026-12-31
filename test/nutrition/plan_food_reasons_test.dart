import 'package:fitnep/nutrition/models/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/nutrition/models/plan_food_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

const _milk = 'allergy:milk';
const _peanut = 'allergy:peanut';

/// A fictional food whose conflicts are its tags, as `allergy:<tag>`.
DietPlanFood _food(
  List<String> tags, {
  String id = 'paneer-plain',
  Map<String, String> reasons = const {},
}) => DietPlanFood(
  foodId: id,
  name: 'Paneer',
  unit: 'g',
  amount: 50,
  allergenTags: tags,
  acknowledgements: reasons,
);

Map<String, String> _conflicts(DietPlanFood food) => {
  for (final tag in food.allergenTags)
    if (tag != 'unknown') 'allergy:$tag': 'Allergy conflict: $tag',
};

/// Foods tagged "unknown" are still being checked.
const _reasons = PlanFoodReasons(conflictsFor: _conflicts, confirmed: _known);
bool _known(DietPlanFood food) => !food.allergenTags.contains('unknown');

void main() {
  // A reason covers the same food and the same conflict only. It must not reach
  // another food, replace a food's own reason or outlive its conflict.
  test("Given reasons shared across foods, when sharing runs, then gaps are filled, ended reasons are dropped, and other foods are skipped", () {
    final shared = _reasons.share([
      _food(['milk'], reasons: {_milk: 'First.', _peanut: 'Ended.'}),
      _food(['milk', 'peanut'], reasons: {_milk: '  '}),
      _food(['milk'], reasons: {_milk: 'Own.'}),
      _food(['milk'], id: 'paneer-other'),
    ]);
    expect(shared.map((food) => food.acknowledgements), [
      {_milk: 'First.'},
      {_milk: 'First.'},
      {_milk: 'Own.'},
      isEmpty,
    ]);
    final again = _reasons.share(shared);
    for (final (index, food) in shared.indexed) {
      expect(again[index], same(food));
    }
  });
}
