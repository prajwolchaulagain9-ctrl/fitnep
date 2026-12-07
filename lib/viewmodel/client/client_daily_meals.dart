import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../repo/authorization/authorization_repository.dart';

final clientDailyMealsProvider = FutureProvider.autoDispose
    .family<ClientMealDay?, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request(_dailyMealsPath(clientId));
      return clientMealDayFromJson(response);
    }, retry: (_, _) => null);

final saveClientMealStatusProvider = Provider((ref) {
  return (
    String clientId,
    ClientMealDay day,
    String mealKey,
    ClientMealStatus status,
  ) async {
    final response = await ref
        .read(authorizationRepositoryProvider)
        .request(
          _dailyMealsPath(clientId),
          method: 'PUT',
          data: {
            'plan_id': day.planId,
            'plan_version': day.version,
            'scheduled_date': day.date,
            'meal_key': mealKey,
            'status': status.name,
          },
        );
    final saved = ClientMealStatus.readSaved(response['status']);
    if (ref.mounted) ref.invalidate(clientDailyMealsProvider(clientId));
    return saved;
  };
});

String _dailyMealsPath(String clientId) =>
    'clients/${Uri.encodeComponent(clientId)}/daily-meals';
