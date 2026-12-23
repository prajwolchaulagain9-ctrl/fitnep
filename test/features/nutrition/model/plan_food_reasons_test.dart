import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/plan_food_reasons.dart';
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

  test("Given unconfirmed foods, when reasons are shared, then they neither give, receive, nor lose reasons", () {
    final foods = [
      _food(['milk', 'unknown'], reasons: {_milk: 'Held.', _peanut: 'Held.'}),
      _food(['milk']),
      _food(['milk', 'unknown']),
    ];
    final shared = _reasons.share(foods);
    for (final (index, food) in foods.indexed) {
      expect(shared[index], same(food));
    }
  });

  test("Given an entered food and an edited food, when reasons are shared, then the entered food brings no copied reason and the edit keeps its own", () {
    final copied = _food(['milk'], reasons: {_milk: 'Copied.'});
    expect(_reasons.entered(copied).acknowledgements, isEmpty);
    expect(
      _reasons
          .entered(copied, previous: _food(['milk'], id: 'paneer-other'))
          .acknowledgements,
      isEmpty,
    );
    final own = _food(['milk', 'peanut'], reasons: {_milk: 'A', _peanut: 'B'});
    expect(_reasons.entered(copied, previous: own).acknowledgements, {
      _milk: 'A',
    });
    // Without any checks nothing is known to have ended.
    const unavailable = PlanFoodReasons(conflictsFor: null, confirmed: _known);
    expect(unavailable.entered(copied).acknowledgements, isEmpty);
    expect(unavailable.entered(copied, previous: own).acknowledgements, {
      _milk: 'A',
      _peanut: 'B',
    });
  });

  test("Given a reason, when its uses are counted, then uses it covers now and uses still unconfirmed are both counted", () {
    const pending = {_milk: 'Allergy conflict: milk'};
    final others = [
      _food(['milk']),
      _food(['peanut']),
      _food(['milk'], id: 'paneer-other'),
      _food(['milk', 'unknown']),
      _food(['unknown']),
      _food(['unknown'], reasons: {_milk: 'Already written.'}),
    ];
    expect(_reasons.uses(_food(['milk']), pending, others), (
      covered: 2,
      unconfirmed: 2,
    ));
    // Written on an unconfirmed food, the reason covers only that row.
    expect(_reasons.uses(_food(['milk', 'unknown']), pending, others), (
      covered: 1,
      unconfirmed: 3,
    ));
  });
}
