import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../model/nutrition/diet_plan_food.dart';
import '../../repo/authorization/authorization_repository.dart';
import 'client_daily_meals.dart';

typedef SwapServing = ({String name, String portion, double calories});
typedef SwapOption = ({String token, SwapServing serving});
typedef SwapPreview = ({SwapServing? current, List<SwapOption> options});

SwapServing _serving(Map data) {
  final food = DietPlanFood.readList([data]).single;
  return (
    name: food.name,
    portion: food.portionLabel,
    calories: (data['kcal'] as num).toDouble(),
  );
}

final foodSwapProvider = Provider((ref) {
  final api = ref.watch(authorizationRepositoryProvider);
  return (
    String clientId,
    ClientMealDay day,
    String mealKey,
    int index, {
    String? token,
  }) async {
    final response = await api.request(
      '${clientDailyMealsPath(clientId)}/swaps',
      method: 'POST',
      data: {
        'plan_id': day.planId,
        'plan_version': day.version,
        'scheduled_date': day.date,
        'meal_key': mealKey,
        'index': index,
        'action': token == null ? 'preview' : 'confirm',
        'token': ?token,
      },
    );
    if (token != null) {
      if (response['confirmed'] != true) {
        throw const FormatException('Swap not confirmed.');
      }
      if (ref.mounted) ref.invalidate(clientDailyMealsProvider(clientId));
      return null;
    }
    return (
      current: response['original'] == null
          ? null
          : _serving(response['original'] as Map),
      options: [
        for (final entry in response['options'] as List)
          (
            token: entry['token'] as String,
            serving: _serving(entry['replacement'] as Map),
          ),
      ],
    );
  };
});
