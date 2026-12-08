import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../repo/authorization/authorization_repository.dart';

final clientMealDateProvider = NotifierProvider.autoDispose
    .family<ClientMealDate, String?, String>(ClientMealDate.new);

class ClientMealDate extends Notifier<String?> {
  ClientMealDate(String _);

  @override
  String? build() => null;

  bool canStep(AsyncValue<ClientMealSchedule> schedule, int days) =>
      _stepTarget(schedule, days) != null;

  void step(AsyncValue<ClientMealSchedule> schedule, int days) {
    if (_stepTarget(schedule, days) case final target?) state = target;
  }

  String? _stepTarget(AsyncValue<ClientMealSchedule> schedule, int days) {
    if (days != -1 && days != 1) return null;
    final current = schedule.value;
    if (schedule.isLoading ||
        schedule.hasError ||
        current == null ||
        current.startUnavailable ||
        current.planNotStarted) {
      return null;
    }
    final date = state ?? current.date;
    final period = current.period;
    if (date == null ||
        date != current.date ||
        period == null ||
        date.compareTo(period.start) < 0 ||
        date.compareTo(period.end) > 0) {
      return null;
    }
    final target = DateTime.parse('${date}T00:00:00Z')
        .add(Duration(days: days))
        .toIso8601String()
        .split('T')
        .first;
    return target.compareTo(period.start) < 0 ||
            target.compareTo(period.end) > 0
        ? null
        : target;
  }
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

typedef ClientMealSaveResult = ({
  ClientMealStatus status,
  bool alreadyRecorded,
});

final saveClientMealStatusProvider = Provider((ref) {
  final pendingSaves =
      <(String, String, int, String, String), Future<ClientMealSaveResult>>{};
  return (
    String clientId,
    ClientMealDay day,
    String mealKey,
    ClientMealStatus status,
  ) {
    final occurrence = (clientId, day.planId, day.version, day.date, mealKey);
    Future<ClientMealSaveResult> save() async {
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
      return (
        status: saved,
        alreadyRecorded: response['already_recorded'] == true,
      );
    }

    return pendingSaves.putIfAbsent(
      occurrence,
      () => save().whenComplete(() {
        pendingSaves.remove(occurrence);
      }),
    );
  };
});

String _dailyMealsPath(String clientId) =>
    'clients/${Uri.encodeComponent(clientId)}/daily-meals';
