class DietPlanFood {
  const DietPlanFood({
    required this.foodId,
    required this.name,
    required this.unit,
    this.amount,
    this.amountText,
  }) : assert(
         (amount == null) != (amountText == null),
         'Provide exactly one quantity for a plan food.',
       );

  final String foodId;
  final String name;
  final String unit;
  final double? amount;

  /// A range or free-text quantity, stored exactly as entered, for example
  /// "50–60 gms" or "2–3 pcs". Text quantities are never estimated.
  final String? amountText;

  static const maxAmountTextLength = 40;

  static List<DietPlanFood> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan foods.');
    return value.map((item) {
      if (item is! Map) throw const FormatException('Invalid plan food.');
      final id = item['food_id'];
      final name = item['name'];
      final unit = item['unit'];
      final amount = item['amount'];
      final amountText = item['amount_text'];
      if (id is! String || name is! String || unit is! String) {
        throw const FormatException('Invalid plan food.');
      }
      if ((amount == null) == (amountText == null)) {
        throw const FormatException('Invalid plan food quantity.');
      }
      if (amount != null) {
        if (amount is! num || !amount.isFinite || amount <= 0) {
          throw const FormatException('Invalid plan food amount.');
        }
        return DietPlanFood(
          foodId: id,
          name: name,
          unit: unit,
          amount: amount.toDouble(),
        );
      }
      if (amountText is! String) {
        throw const FormatException('Invalid plan food quantity.');
      }
      final text = amountText.trim();
      if (text.isEmpty ||
          text.length > maxAmountTextLength ||
          RegExp(r'[\x00-\x1F\x7F]').hasMatch(text)) {
        throw const FormatException('Invalid plan food quantity.');
      }
      return DietPlanFood(foodId: id, name: name, unit: unit, amountText: text);
    }).toList();
  }

  String get portionLabel => amountText ?? '${formatFoodNumber(amount!)} $unit';

  /// Matches the backend's custom-food ID rule (`isCustomFoodId`), so seeded
  /// catalogue IDs are never presented as custom foods.
  static final _customFoodId = RegExp(r'^custom-[a-f0-9]{64}$');
  bool get isCustom => _customFoodId.hasMatch(foodId);

  Map<String, Object> toSelection() => amountText == null
      ? {'food_id': foodId, 'amount': amount!}
      : {'food_id': foodId, 'amount_text': amountText!};
}

String formatFoodNumber(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
