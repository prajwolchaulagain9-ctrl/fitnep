class DietPlanFood {
  const DietPlanFood({
    required this.foodId,
    required this.name,
    required this.unit,
    required this.amount,
  });

  final String foodId;
  final String name;
  final String unit;
  final double amount;

  static List<DietPlanFood> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan foods.');
    return value.map((item) {
      if (item
          case {
            'food_id': final String id,
            'name': final String name,
            'unit': final String unit,
            'amount': final num amount,
          }
          when amount.isFinite && amount > 0) {
        return DietPlanFood(
          foodId: id,
          name: name,
          unit: unit,
          amount: amount.toDouble(),
        );
      }
      throw const FormatException('Invalid plan food.');
    }).toList();
  }

  String get portionLabel => '${formatFoodNumber(amount)} $unit';
  bool get isCustom => foodId.startsWith('custom-');

  Map<String, Object> toSelection() => {'food_id': foodId, 'amount': amount};
}

String formatFoodNumber(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
