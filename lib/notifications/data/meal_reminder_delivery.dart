import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../client/models/client_meals.dart';
import '../../client/providers/client_daily_meals.dart'
    show clientDailyMealsPath;
import '../../authentication/data/hosted_session_service.dart';
import '../../shared/data/authorization_repository.dart';
import '../../shared/data/api_client.dart';
import '../../shared/data/backend_resolver.dart';
import '../../shared/data/firebase_providers.dart';
import '../../shared/data/token_storage.dart';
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
    if (auth.currentUser?.uid != uid) {
      await channel.invokeMethod<void>('decisions', _reject(reminders));
      return;
    }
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

    Future<void> report(Map<String, bool> decisions) async {
      if (auth.currentUser?.uid == uid && decisions.isNotEmpty) {
        await channel.invokeMethod<void>('decisions', decisions);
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
        mealReminderDecisions(meals, preferences, readDay).then(report),
      if (weight != null)
        report({
          weight['id'] as String: shouldDeliverWeightReminder(
            weight,
            preferences,
          ),
        }),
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

Map<String, bool> _reject(List<Map<String, dynamic>> reminders) => {
  for (final reminder in reminders) reminder['id'] as String: false,
};

Future<Map<String, bool>> mealReminderDecisions(
  List<Map<String, dynamic>> reminders,
  ReminderPreferences preferences,
  Future<Map<String, dynamic>> Function(String date) readDay,
) async {
  if (!preferences.mealEnabled) return _reject(reminders);

  final leadTime = Duration(minutes: preferences.mealMinutesBefore)
      .inMilliseconds;
  final byDate = <String, List<Map<String, dynamic>>>{};
  final decisions = <String, bool>{};
  for (final reminder in reminders) {
    final mealAt = reminder['mealAt'];
    final notifyAt = reminder['notifyAt'];
    final scheduledAt = reminder['scheduledAt'] ?? notifyAt;
    if (mealAt is! int ||
        notifyAt is! int ||
        mealAt - notifyAt != leadTime ||
        scheduledAt is! int ||
        scheduledAt < notifyAt ||
        scheduledAt >= mealAt) {
      decisions[reminder['id'] as String] = false;
      continue;
    }
    (byDate[reminder['date'] as String] ??= []).add(reminder);
  }
  final checked = await Future.wait(
    byDate.entries.map((entry) async {
      try {
        final schedule = clientMealScheduleFromJson(await readDay(entry.key));
        final day = schedule.day;
        final today = schedule.today;
        if (day == null ||
            day.date != entry.key ||
            (today != null && day.date.compareTo(today) < 0)) {
          return _reject(entry.value);
        }
        final mealTimes = {
          for (final meal in day.meals)
            if (meal.time case final time?)
              meal.key: clientMealTimeUtc(
                day.date,
                time,
              ).millisecondsSinceEpoch,
        };
        return {
          for (final reminder in entry.value)
            reminder['id'] as String:
                reminder['planId'] == day.planId &&
                reminder['planVersion'] == day.version &&
                mealTimes[reminder['mealKey']] == reminder['mealAt'] &&
                day.statuses[reminder['mealKey']] != ClientMealStatus.logged,
        };
      } on AuthorizationRequestFailure catch (error) {
        return switch (error.statusCode) {
          400 || 401 || 403 || 404 => _reject(entry.value),
          _ => <String, bool>{},
        };
      } catch (_) {
        return <String, bool>{};
      }
    }),
  );
  for (final day in checked) {
    decisions.addAll(day);
  }
  return decisions;
}
