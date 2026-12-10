import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/role_permissions.dart';
import '../../model/client/client_meals.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/notifications/android_meal_reminders.dart';
import '../../repo/notifications/reminder_preferences_repository.dart';
import '../authentication/authentication_controller.dart';
import '../authorization/account_session.dart';
import '../client/client_daily_meals.dart';

final _reminderOwnerProvider =
    Provider<({String? eligibleUid, String? retainedUid})?>((ref) {
      final auth = ref.watch(
        authenticationStateProvider.select(
          (state) => state.whenData((user) => user?.uid),
        ),
      );
      if (auth.isLoading || auth.hasError) return null;
      final uid = auth.value;
      if (uid == null) return (eligibleUid: null, retainedUid: null);

      final session = ref.watch(accountSessionProvider);
      final account = session.value;
      final eligible =
          !session.isLoading &&
          !session.hasError &&
          account != null &&
          account.id == uid &&
          account.isActive &&
          account.role == FitNepRole.client;
      final sessionPending =
          session.isLoading ||
          (session.hasError && !_accessDenied(session.error));
      return (
        eligibleUid: eligible ? uid : null,
        retainedUid: eligible || sessionPending ? uid : null,
      );
    });

final mealReminderSyncProvider =
    FutureProvider.autoDispose<MealReminderAccess?>((ref) async {
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      var current = true;
      ref.onDispose(() => current = false);

      final owner = ref.watch(_reminderOwnerProvider);
      if (owner == null) return null;
      final alarms = ref.watch(androidMealRemindersProvider);
      final uid = owner.eligibleUid;
      final preferences = uid != null
          ? ref.watch(
              reminderPreferencesProvider(uid).select(
                (state) => state.whenData(
                  (value) => (
                    enabled: value.mealEnabled,
                    minutes: value.mealMinutesBefore,
                    revision: value.mealEnabled ? value.mealRevision : 0,
                  ),
                ),
              ),
            )
          : null;
      if (uid != null && preferences?.asData?.value.enabled == true) {
        ref.listen(clientDailyMealsProvider(uid), (_, schedule) {
          if (!schedule.isLoading && schedule.asData != null) {
            ref.invalidateSelf();
          }
        }, weak: true);
      }
      await alarms.retainOnly(owner.retainedUid);
      if (!current ||
          uid == null ||
          preferences == null ||
          preferences.isLoading) {
        return null;
      }

      if (_accessDenied(preferences.error) ||
          preferences.value?.enabled == false) {
        await alarms.replace(uid, []);
        return null;
      }
      final settings = preferences.asData?.value;
      if (settings == null) return null;

      final access = await alarms.access();
      if (!current) return null;
      if (access != MealReminderAccess.ready) {
        await alarms.replace(uid, []);
        return access;
      }

      try {
        final plan = await ref
            .read(authorizationRepositoryProvider)
            .request(clientDailyMealsPath(uid), query: {'scope': 'plan'});
        if (!current) return null;
        await alarms.replace(
          uid,
          upcomingMealReminders(
            plan,
            now: DateTime.now(),
            minutesBefore: settings.minutes,
          ),
        );
      } catch (error) {
        if (current && _accessDenied(error)) await alarms.replace(uid, []);
        rethrow;
      }
      return access;
    }, retry: (_, _) => null);

final weightReminderSyncProvider =
    FutureProvider.autoDispose<MealReminderAccess?>((ref) async {
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      var current = true;
      ref.onDispose(() => current = false);

      final owner = ref.watch(_reminderOwnerProvider);
      if (owner == null) return null;
      final uid = owner.eligibleUid;
      final alarms = ref.watch(androidMealRemindersProvider);
      final preferences = uid == null
          ? null
          : ref.watch(
              reminderPreferencesProvider(uid).select(
                (state) => state.whenData(
                  (value) => (
                    enabled: value.weightEnabled,
                    schedule: value.weightSchedule,
                    completed: value.weightCompletedPeriod,
                  ),
                ),
              ),
            );
      await alarms.retainOnly(owner.retainedUid);
      if (!current ||
          uid == null ||
          preferences == null ||
          preferences.isLoading) {
        return null;
      }

      final settings = preferences.asData?.value;
      if (_accessDenied(preferences.error) ||
          (settings != null &&
              (!settings.enabled || settings.schedule == null))) {
        await alarms.replaceWeight(uid, null, null);
        return null;
      }
      if (settings == null) return null;

      final access = await alarms.weightAccess();
      if (current) {
        await alarms.replaceWeight(uid, settings.schedule, settings.completed);
      }
      return access;
    }, retry: (_, _) => null);

bool _accessDenied(Object? error) => switch (error) {
  AuthorizationRequestFailure(statusCode: 401 || 403) ||
  FirebaseException(code: 'permission-denied' || 'unauthenticated') => true,
  _ => false,
};
