import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';

class DietPlanPortions extends StatelessWidget {
  const DietPlanPortions({required this.foods, super.key});

  final List<DietPlanFood> foods;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text('Food portions', style: Theme.of(context).textTheme.titleSmall),
        for (final food in foods)
          Text(
            '${food.name} · ${food.portionLabel}${food.isCustom ? ' · Custom' : ''}',
          ),
      ],
    );
  }
}
