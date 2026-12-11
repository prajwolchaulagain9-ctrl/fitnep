import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../repo/authentication/hosted_session_service.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/published_diet_plan_cache.dart';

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
      final cache = ref.read(publishedDietPlanCacheProvider);
      final load = cache.beginLoad();
      try {
        final response = await ref
            .watch(authorizationRepositoryProvider)
            .request(
              clientDailyMealsPath(clientId),
              query: date == null ? null : {'date': date},
            );
        final schedule = clientMealScheduleFromJson(response);
        if (date != null && schedule.date != date) {
          throw const FormatException('Unexpected meal date.');
        }
        if (response['plan'] case final Map<String, dynamic> plan
            when ref.mounted) {
          unawaited(_savePublishedMealPlan(ref, cache, clientId, load, plan));
        }
        return schedule;
      } catch (error) {
        if (error is AuthorizationRequestFailure && error.isAccessDenied) {
          unawaited(cache.finishLoad(clientId, load, null));
        }
        if (kDebugMode) {
          final detail = switch (error) {
            AuthorizationRequestFailure(
              :final host,
              :final statusCode,
              :final type,
            ) =>
              '$host: ${statusCode == null ? type.name : 'HTTP $statusCode'}',
            _ => error.runtimeType.toString(),
          };
          debugPrint('FitNEP GET /clients/:id/daily-meals failed ($detail).');
        }
        rethrow;
      }
    }, retry: (_, _) => null);

Future<void> _savePublishedMealPlan(
  Ref ref,
  PublishedDietPlanCache cache,
  String clientId,
  int load,
  Map<String, dynamic> plan,
) async {
  try {
    final session = await ref
        .read(hostedSessionServiceProvider)
        .readExistingFor(clientId);
    if (session != null && ref.mounted) {
      await cache.finishLoad(clientId, load, plan, sessionId: session);
    }
  } catch (_) {
    // A missing offline session must not affect the live Meals screen.
  }
}

String? clientMealLoadHelp(Object error) => switch (error) {
  AuthorizationRequestFailure(statusCode: 401) =>
    'Your session has ended. Please sign in again.',
  AuthorizationRequestFailure(statusCode: 403) =>
    'Your account does not have access to these meals.',
  AuthorizationRequestFailure(statusCode: 404) =>
    'The connected server does not support daily meals. Contact support.',
  AuthorizationRequestFailure(statusCode: final int status)
      when status >= 500 =>
    'The meal service is temporarily unavailable. Please try again later.',
  AuthorizationRequestFailure(isConnectionFailure: true) =>
    'Check your internet connection and try again.',
  FormatException() ||
  TypeError() ||
  ArgumentError() => 'The server returned an unexpected meal schedule.',
  _ => null,
};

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
            clientDailyMealsPath(clientId),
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

String clientDailyMealsPath(String clientId) =>
    'clients/${Uri.encodeComponent(clientId)}/daily-meals';
