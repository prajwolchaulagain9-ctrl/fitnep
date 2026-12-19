import 'diet_plan_food.dart';

/// The written reasons ([DietPlanFood.acknowledgements]) of the foods in one
/// plan, with the same rules in the day-wise editor and the flat plan editor.
///
/// A reason belongs to one exact food ID and one conflict ID, as on the server.
class PlanFoodReasons {
  const PlanFoodReasons({required this.conflictsFor, required this.confirmed});

  /// The food's conflicts by ID, or null while the client's intake is not
  /// available.
  final Map<String, String> Function(DietPlanFood food)? conflictsFor;

  /// Whether [conflictsFor] is final for a food. Until then, a conflict it
  /// does not name may only be unknown.
  final bool Function(DietPlanFood food) confirmed;

  /// [foods] in the same order, each with the reasons it should hold now.
  /// Foods that need no change are returned as they are.
  ///
  /// Reasons for conflicts a confirmed food no longer has are removed, so a
  /// conflict that returns needs a new one. The others are then given to every
  /// confirmed use of the same food with the same conflict, without replacing
  /// a reason it already has. Unconfirmed foods are left alone.
  List<DietPlanFood> share(List<DietPlanFood> foods) {
    final conflictsFor = this.conflictsFor;
    if (conflictsFor == null ||
        foods.every((food) => food.acknowledgements.isEmpty)) {
      return foods;
    }
    final reasons = <String, Map<String, String>>{};
    for (final food in foods) {
      if (food.acknowledgements.isEmpty || !confirmed(food)) continue;
      final conflicts = conflictsFor(food);
      for (final MapEntry(key: conflict, value: reason)
          in food.acknowledgements.entries) {
        if (reason.trim().isEmpty || !conflicts.containsKey(conflict)) continue;
        (reasons[food.foodId] ??= {}).putIfAbsent(conflict, () => reason);
      }
    }
    return [for (final food in foods) _withReasons(food, reasons[food.foodId])];
  }

  DietPlanFood _withReasons(DietPlanFood food, Map<String, String>? shared) {
    final own = food.acknowledgements;
    if ((own.isEmpty && shared == null) || !confirmed(food)) return food;
    String? written(String? reason) =>
        (reason ?? '').trim().isEmpty ? null : reason;
    final updated = {
      for (final conflict in conflictsFor!(food).keys)
        conflict: ?written(own[conflict]) ?? shared?[conflict],
    };
    final unchanged =
        updated.length == own.length &&
        updated.entries.every((entry) => own[entry.key] == entry.value);
    return unchanged ? food : food.withAcknowledgements(updated);
  }

  /// [food] as it enters the plan, or replaces [previous] in its row.
  ///
  /// The pickers copy the reasons of another use, or of the saved plan. Only
  /// an edited food keeps the reasons its own row held, except those for a
  /// conflict the edit itself ended; [share] adds the applicable others.
  DietPlanFood entered(DietPlanFood food, {DietPlanFood? previous}) {
    final conflictsFor = this.conflictsFor;
    final own = previous?.foodId == food.foodId
        ? previous!.acknowledgements
        : const <String, String>{};
    if (own.isEmpty || conflictsFor == null) {
      return food.withAcknowledgements(own);
    }
    final before = conflictsFor(previous!);
    final after = conflictsFor(food);
    return food.withAcknowledgements({
      for (final entry in own.entries)
        if (after.containsKey(entry.key) ||
            (!confirmed(food) && !before.containsKey(entry.key)))
          entry.key: entry.value,
    });
  }

  /// What one reason written on [food] for the [pending] conflicts covers now:
  /// `covered` uses, this one included, and `unconfirmed` further uses of the
  /// food that may need it but whose checks (or this food's) are not
  /// confirmed. [others] are the plan's other rows.
  ({int covered, int unconfirmed}) uses(
    DietPlanFood food,
    Map<String, String> pending,
    Iterable<DietPlanFood> others,
  ) {
    var covered = 1;
    var unconfirmed = 0;
    for (final other in others.where((use) => use.foodId == food.foodId)) {
      final known = confirmed(other);
      final matches =
          conflictsFor?.call(other).keys.any(pending.containsKey) ?? false;
      if (matches && known && confirmed(food)) {
        covered++;
      } else if ((matches || !known) &&
          pending.keys.any(
            (key) => (other.acknowledgements[key] ?? '').trim().isEmpty,
          )) {
        unconfirmed++;
      }
    }
    return (covered: covered, unconfirmed: unconfirmed);
  }
}
