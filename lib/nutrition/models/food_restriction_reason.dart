enum FoodRestrictionReason {
  conflict,
  informationRequired;

  static FoodRestrictionReason? fromApi(Object? value) => switch (value) {
    'restrictions-conflict' => conflict,
    'restriction-information-required' => informationRequired,
    _ => null,
  };
}
