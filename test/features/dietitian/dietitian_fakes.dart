import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/assigned_client.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_meal_adherence_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// A dietitian-facing API fake that records every path it is asked for.
class DietitianApi extends Fake implements AuthorizationRepository {
  DietitianApi({
    this.consultations = const [],
    this.role = 'dietitian',
    this.failedAgendaLoads = 0,
    this.summary = const {
      'assigned_clients': 4,
      'intakes_to_review': 5,
      'plans_awaiting_review': 1,
      'plans_to_prepare': 3,
      'plans_returned': 2,
    },
    this.failedSummaryLoads = 0,
    this.summaryGate,
    this.mealAdherenceByDate = const {},
    this.mealAdherenceByClient = const {},
    this.failedMealAdherenceLoads = 0,
    this.mealAdherenceGate,
    this.mealAdherenceError,
  });

  /// Pages of `dietitian/pending-intake-reviews`; page N is asked for with
  /// the cursor "N". The first [failedReviewLoads] requests fail.
  List<List<Map<String, dynamic>>> reviewPages = const [[]];
  int failedReviewLoads = 0;

  /// The `dietitian/task-summary` answer. The first [failedTaskSummaries]
  /// requests fail.
  Map<String, dynamic> taskSummary = const {
    'date': '2026-12-20',
    'today': {
      'intake_reviews': 1,
      'consultations': 2,
      'follow_ups': 0,
      'plans_submitted': 3,
    },
    'this_month': {
      'intake_reviews': 11,
      'consultations': 12,
      'follow_ups': 13,
      'plans_submitted': 14,
    },
  };
  int failedTaskSummaries = 0;

  final List<Map<String, dynamic>> consultations;
  final String role;
  final paths = <String>[];

  /// The first N agenda requests fail, as a lost connection would.
  int failedAgendaLoads;

  /// The `dietitian/dashboard-summary` answer (fictional counts).
  Map<String, dynamic> summary;

  /// The first N summary requests fail, as a lost connection would.
  int failedSummaryLoads;

  /// When set, summary requests wait for it before answering.
  Completer<void>? summaryGate;

  /// Meal adherence responses keyed by Nepal calendar date (YYYY-MM-DD).
  final Map<String, Map<String, dynamic>> mealAdherenceByDate;

  /// Meal adherence responses keyed by client ID, then date. When a client is
  /// present here it takes precedence over [mealAdherenceByDate].
  final Map<String, Map<String, Map<String, dynamic>>> mealAdherenceByClient;

  /// The first N meal-adherence requests fail, as a lost connection would.
  int failedMealAdherenceLoads;

  /// When set, meal-adherence requests wait for it before answering.
  Completer<void>? mealAdherenceGate;

  /// When set, meal-adherence requests throw this error.
  Object? mealAdherenceError;

  /// The `date` query sent with each meal-adherence request.
  final mealAdherenceDates = <String?>[];

  static Map<String, dynamic> account(String role) => {
    'id': 'dietitian-1',
    'role': role,
    'account_status': 'active',
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    'full_name': 'Dt. Pratik Ojha',
    'email': 'pratik@example.test',
  };

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    paths.add(path);
    if (path.endsWith('/meal-adherence')) {
      await mealAdherenceGate?.future;
      final requestedDate = query?['date'] as String?;
      mealAdherenceDates.add(requestedDate);
      if (failedMealAdherenceLoads > 0) {
        failedMealAdherenceLoads--;
        throw StateError('meal adherence unavailable');
      }
      if (mealAdherenceError case final error?) throw error;
      final today = nepalCalendarDateString();
      final date = requestedDate ?? today;
      final clientId = RegExp(
        r'^dietitian/assigned-clients/([^/]+)/meal-adherence$',
      ).firstMatch(path)?.group(1);
      final byDate =
          (clientId == null ? null : mealAdherenceByClient[clientId]) ??
          mealAdherenceByDate;
      return byDate[date] ??
          byDate[today] ??
          emptyMealAdherenceJson(date: date, today: today);
    }
    if (path == 'dietitian/consultations' && failedAgendaLoads > 0) {
      failedAgendaLoads--;
      throw StateError('agenda unavailable');
    }
    if (path == 'dietitian/pending-intake-reviews') {
      if (failedReviewLoads > 0) {
        failedReviewLoads--;
        throw StateError('reviews unavailable');
      }
      final page = int.parse(query?['after'] as String? ?? '0');
      return {
        'reviews': reviewPages[page],
        'next_cursor': page + 1 < reviewPages.length ? '${page + 1}' : null,
      };
    }
    if (path == 'dietitian/task-summary') {
      if (failedTaskSummaries > 0) {
        failedTaskSummaries--;
        throw StateError('task summary unavailable');
      }
      return taskSummary;
    }
    if (path == 'dietitian/dashboard-summary') {
      await summaryGate?.future;
      if (failedSummaryLoads > 0) {
        failedSummaryLoads--;
        throw StateError('summary unavailable');
      }
      return summary;
    }
    return switch (path) {
      'dietitian/consultations' => {'consultations': consultations},
      'profile/me' => {'account': account(role)},
      'clients/client-1/consultations' => {'consultations': const []},
      'clients/client-1/onboarding' => {
        'onboarding': {
          'steps': [
            {'key': 'payment', 'label': 'Payment', 'state': 'completed'},
            {
              'key': 'intake',
              'label': 'Intake Submission',
              'state': 'in_progress',
            },
          ],
          'current_step': 'intake',
          'completed_count': 1,
          'total': 2,
        },
      },
      _ => <String, dynamic>{},
    };
  }

  @override
  Future<AssignedClientPage> assignedClients({
    String? search,
    AssignedClientPlanStatus? planStatus,
    String? after,
  }) async {
    paths.add('clients/assigned');
    return (
      clients: [
        AssignedClient.fromJson({
          'id': 'client-1',
          'full_name': 'Asha Sharma Thapa Magar',
          'email': 'asha.sharma.long.address@example.test',
          'plan_status': 'returned',
          'package_status': 'active',
          'intake_status': 'information_requested',
          'onboarding': {
            'current_step': 'intake',
            'current_step_label': 'Intake Submission',
            'completed_count': 3,
            'total': 6,
          },
          'last_activity_at': '2026-11-30T05:00:00Z',
        }),
      ],
      nextCursor: null,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    paths.add(path);
    return const [];
  }
}

class NoNotifications extends Fake implements NotificationRepository {
  @override
  Future<List<NotificationEntity>> getNotifications() async => const [];
}

FitNepAccount dietitianAccount([FitNepRole role = FitNepRole.dietitian]) =>
    FitNepAccount.fromJson(DietitianApi.account(role.name));

Map<String, dynamic> consultationJson(
  String id,
  DateTime at, {
  String status = 'scheduled',
  String client = 'Asha Sharma',
}) => {
  'id': id,
  'client_id': 'client-1',
  'client_name': client,
  'scheduled_at': at.toUtc().toIso8601String(),
  'duration_minutes': 30,
  'mode': 'video',
  'status': status,
};

Map<String, dynamic> emptyMealAdherenceJson({
  required String date,
  String? today,
  Map<String, dynamic>? plan,
  List<Map<String, dynamic>> meals = const [],
  double percentage = 0,
  int reported = 0,
  int pending = 0,
  String? planPeriodStart,
  String? planPeriodEnd,
  int? day,
}) => {
  'scheduled_date': date,
  'today': today ?? date,
  'plan_period': planPeriodStart == null || planPeriodEnd == null
      ? null
      : {'start': planPeriodStart, 'end': planPeriodEnd},
  'day': ?day,
  'plan': plan,
  'adherence': {
    'scheduled_meals': meals.length,
    'reported_meals': reported,
    'pending_meals': pending,
    'earned_points': 0,
    'eligible_points': 0,
    'percentage': percentage,
    'is_complete': meals.isNotEmpty && pending == 0,
  },
  'meals': meals,
  'reported_meals': reported,
  'pending_meals': pending,
};

Map<String, dynamic> mealAdherenceItemJson({
  required String key,
  required String name,
  required String planId,
  required int planVersion,
  String? scheduledTime,
  String trackingState = 'pending',
  String? adherenceStatus,
  String? note,
  String? photoUrl,
  String? loggedAt,
  String? updatedAt,
  List<Map<String, dynamic>> history = const [],
}) => {
  'key': key,
  'name': name,
  'scheduled_time': scheduledTime,
  'plan_id': planId,
  'plan_version': planVersion,
  'tracking_state': trackingState,
  'adherence_status': adherenceStatus,
  'note': note,
  'photo_url': photoUrl,
  'logged_at': loggedAt,
  'updated_at': updatedAt,
  'history': history,
};
