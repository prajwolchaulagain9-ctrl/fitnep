import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../viewmodel/client/client_daily_meals.dart'
    show clientDailyMealsPath;
import '../authentication/hosted_session_service.dart';
import '../authorization/authorization_repository.dart';
import '../shared/api_client.dart';
import '../shared/backend_resolver.dart';
import '../shared/firebase_providers.dart';
import '../shared/token_storage.dart';
import 'reminder_preferences_repository.dart';

Future<void> verifyReminderDelivery(
  List<String> arguments,
  Future<void> Function(List<String>) approve,
) async {
  final container = ProviderContainer();
  ApiClient? client;
  try {
    final [uid, pending] = arguments;
    final reminders = (jsonDecode(pending) as List)
        .cast<Map<String, dynamic>>();
    await container.read(firebaseInitializationProvider.future);
    final auth = container.read(firebaseAuthProvider);
    if (auth.currentUser?.uid != uid) return;

    Future<void> report(List<String> allowed) async {
      if (auth.currentUser?.uid == uid && allowed.isNotEmpty) {
        await approve(allowed);
      }
    }

    Future<void> checkMeals(List<Map<String, dynamic>> meals) async {
      final sessions = container.read(hostedSessionServiceProvider);
      final api = client = ApiClient(
        tokenStorage: TokenStorage(auth: auth, expectedUid: uid),
        sessionId: () => sessions.readExistingFor(uid),
        resolveBackend: container.read(backendResolverProvider).resolve,
      );
      api.dio.options.headers['Cache-Control'] = 'no-cache';
      final repository = AuthorizationRepository(
        api.dio,
        container.read(firestoreProvider),
      );
      await report(
        await unloggedMealReminderIds(
          meals,
          (date) => repository.request(
            clientDailyMealsPath(uid),
            query: {'date': date},
          ),
        ),
      );
    }

    Future<void> checkWeight(Map<String, dynamic> reminder) async {
      final preferences = await container
          .read(reminderPreferencesRepositoryProvider)
          .readFromServer(uid);
      if (shouldDeliverWeightReminder(reminder, preferences)) {
        await report([reminder['id'] as String]);
      }
    }

    final meals = reminders
        .where((reminder) => reminder['kind'] != 'weight')
        .toList();
    final weight = reminders
        .where((reminder) => reminder['kind'] == 'weight')
        .firstOrNull;
    await Future.wait([
      if (meals.isNotEmpty) checkMeals(meals),
      if (weight != null) checkWeight(weight),
    ]);
  } catch (_) {
    return;
  } finally {
    client?.dio.close(force: true);
    container.dispose();
  }
}

bool shouldDeliverWeightReminder(
  Map<String, dynamic> reminder,
  ReminderPreferences preferences,
) {
  final schedule = preferences.weightSchedule;
  final periodAt = reminder['periodAt'];
  return preferences.weightEnabled &&
      schedule != null &&
      periodAt is int &&
      reminder['firstDueAt'] == schedule.firstDueAt.millisecondsSinceEpoch &&
      reminder['everyDays'] == schedule.everyDays &&
      preferences.weightCompletedPeriod?.millisecondsSinceEpoch != periodAt;
}

Future<List<String>> unloggedMealReminderIds(
  List<Map<String, dynamic>> reminders,
  Future<Map<String, dynamic>> Function(String date) readDay,
) async {
  final byDate = <String, List<Map<String, dynamic>>>{};
  for (final reminder in reminders) {
    (byDate[reminder['date'] as String] ??= []).add(reminder);
  }
  final allowed = await Future.wait(
    byDate.entries.map((entry) async {
      try {
        final day = clientMealScheduleFromJson(await readDay(entry.key)).day;
        if (day == null || day.date != entry.key) return <String>[];
        return [
          for (final reminder in entry.value)
            if (reminder['planId'] == day.planId &&
                reminder['planVersion'] == day.version &&
                day.meals.any((meal) => meal.key == reminder['mealKey']) &&
                day.statuses[reminder['mealKey']] != ClientMealStatus.logged)
              reminder['id'] as String,
        ];
      } catch (_) {
        return <String>[];
      }
    }),
  );
  return allowed.expand((ids) => ids).toList();
}
