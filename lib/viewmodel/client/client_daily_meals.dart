import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../repo/authorization/authorization_repository.dart';

final clientMealDateProvider = NotifierProvider.autoDispose
    .family<ClientMealDate, String?, String>(ClientMealDate.new);

class ClientMealDate extends Notifier<String?> {
  ClientMealDate(String _);

  @override
  String? build() => null;

  void select(String date) => state = date;
}

final clientDailyMealsProvider = FutureProvider.autoDispose
    .family<ClientMealSchedule, String>((ref, clientId) async {
      final date = ref.watch(clientMealDateProvider(clientId));
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request(
            _dailyMealsPath(clientId),
            query: date == null ? null : {'date': date},
          );
      final schedule = clientMealScheduleFromJson(response);
      if (date != null && schedule.date != date) {
        throw const FormatException('Unexpected meal date.');
      }
      return schedule;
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
    if (ref.mounted) {
      final selected = ref.read(clientMealDateProvider(clientId));
      if (selected == null || selected == day.date) {
        ref.invalidate(clientDailyMealsProvider(clientId));
      }
    }
    return saved;
  };
});

String _dailyMealsPath(String clientId) =>
    'clients/${Uri.encodeComponent(clientId)}/daily-meals';
