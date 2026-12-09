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

final mealReminderSyncProvider =
    FutureProvider.autoDispose<MealReminderAccess?>((ref) async {
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      var current = true;
      ref.onDispose(() => current = false);

      final auth = ref.watch(
        authenticationStateProvider.select(
          (state) => state.whenData((user) => user?.uid),
        ),
      );
      if (auth.isLoading || auth.hasError) return null;

      final alarms = ref.watch(androidMealRemindersProvider);
      final uid = auth.value;
      if (uid == null) {
        await alarms.retainOnly(null);
        return null;
      }

      final session = ref.watch(accountSessionProvider);
      final account = session.value;
      final eligible =
          !session.isLoading &&
          !session.hasError &&
          account != null &&
          account.id == uid &&
          account.isActive &&
          account.role == FitNepRole.client;
      final preferences = eligible
          ? ref.watch(
              reminderPreferencesProvider(uid).select(
                (state) => state.whenData(
                  (value) => (
                    enabled: value.mealEnabled,
                    minutes: value.mealMinutesBefore,
                  ),
                ),
              ),
            )
          : null;
      final sessionPending =
          session.isLoading ||
          (session.hasError && !_accessDenied(session.error));
      await alarms.retainOnly(eligible || sessionPending ? uid : null);
      if (!current || preferences == null || preferences.isLoading) return null;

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

bool _accessDenied(Object? error) => switch (error) {
  AuthorizationRequestFailure(statusCode: 401 || 403) ||
  FirebaseException(code: 'permission-denied' || 'unauthenticated') => true,
  _ => false,
};
