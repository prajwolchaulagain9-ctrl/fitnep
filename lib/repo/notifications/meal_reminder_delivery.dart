import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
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
  MethodChannel channel,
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
    final firestore = container.read(firestoreProvider);
    final history = firestore.collection('users/$uid/notifications');
    channel.setMethodCallHandler((call) async {
      if (call.method != 'delivered') throw MissingPluginException();
      if (auth.currentUser?.uid != uid) return;
      final receipts = (call.arguments as List).cast<Map>();
      await Future.wait(
        receipts.map((receipt) {
          final id = receipt['id'] as String;
          return history.doc(id).set({
            'recipient_id': uid,
            'type': receipt['type'],
            'reference_id': receipt['reference_id'],
            'title': receipt['title'],
            'message': receipt['message'],
            'created_at': Timestamp.fromMillisecondsSinceEpoch(
              receipt['post_time'] as int,
            ),
            'event_key': id,
            'is_read': false,
          });
        }),
      );
    });
    final preferences = await container
        .read(reminderPreferencesRepositoryProvider)
        .readFromServer(uid);

    Future<void> report(List<String> allowed) async {
      if (auth.currentUser?.uid == uid && allowed.isNotEmpty) {
        await channel.invokeMethod<void>('approved', allowed);
      }
    }

    Future<Map<String, dynamic>> readDay(String date) {
      final sessions = container.read(hostedSessionServiceProvider);
      final api = client ??= ApiClient(
        tokenStorage: TokenStorage(auth: auth, expectedUid: uid),
        sessionId: () => sessions.readExistingFor(uid),
        resolveBackend: container.read(backendResolverProvider).resolve,
      );
      api.dio.options.headers['Cache-Control'] = 'no-cache';
      final repository = AuthorizationRepository(api.dio, firestore);
      return repository.request(
        clientDailyMealsPath(uid),
        query: {'date': date},
      );
    }

    final meals = reminders
        .where((reminder) => reminder['kind'] != 'weight')
        .toList();
    final weight = reminders
        .where((reminder) => reminder['kind'] == 'weight')
        .firstOrNull;
    await Future.wait([
      if (meals.isNotEmpty)
        eligibleMealReminderIds(meals, preferences, readDay).then(report),
      if (weight != null && shouldDeliverWeightReminder(weight, preferences))
        report([weight['id'] as String]),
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

Future<List<String>> eligibleMealReminderIds(
  List<Map<String, dynamic>> reminders,
  ReminderPreferences preferences,
  Future<Map<String, dynamic>> Function(String date) readDay,
) async {
  if (!preferences.mealEnabled) return [];

  final leadTime = Duration(minutes: preferences.mealMinutesBefore)
      .inMilliseconds;
  final byDate = <String, List<Map<String, dynamic>>>{};
  for (final reminder in reminders) {
    final mealAt = reminder['mealAt'];
    final notifyAt = reminder['notifyAt'];
    if (mealAt is! int || notifyAt is! int || mealAt - notifyAt != leadTime) {
      continue;
    }
    (byDate[reminder['date'] as String] ??= []).add(reminder);
  }
  final allowed = await Future.wait(
    byDate.entries.map((entry) async {
      try {
        final day = clientMealScheduleFromJson(await readDay(entry.key)).day;
        if (day == null || day.date != entry.key) return <String>[];
        final mealTimes = {
          for (final meal in day.meals)
            if (meal.time case final time?)
              meal.key: clientMealTimeUtc(
                day.date,
                time,
              ).millisecondsSinceEpoch,
        };
        return [
          for (final reminder in entry.value)
            if (reminder['planId'] == day.planId &&
                reminder['planVersion'] == day.version &&
                mealTimes[reminder['mealKey']] == reminder['mealAt'] &&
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
