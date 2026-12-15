import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/assigned_client.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// A dietitian-facing API fake that records every path it is asked for.
class DietitianApi extends Fake implements AuthorizationRepository {
  DietitianApi({
    this.consultations = const [],
    this.role = 'dietitian',
    this.failedAgendaLoads = 0,
    this.summary = const {
      'assigned_clients': 4,
      'plans_awaiting_review': 1,
      'plans_to_prepare': 3,
      'plans_returned': 2,
    },
    this.failedSummaryLoads = 0,
    this.summaryGate,
  });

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
  }) async {
    paths.add(path);
    if (path == 'dietitian/consultations' && failedAgendaLoads > 0) {
      failedAgendaLoads--;
      throw StateError('agenda unavailable');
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
