import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/shared/app_config.dart';
import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';
import '../shared/firebase_providers.dart';
import '../../model/authorization/account.dart';
import '../../model/authorization/assigned_client.dart';
import '../../model/authorization/plan_review.dart';

final authorizationRepositoryProvider = Provider<AuthorizationRepository>(
  (ref) => AuthorizationRepository(
    ref.watch(apiClientProvider).dio,
    ref.watch(firestoreProvider),
  ),
);

class PlanAlreadySubmittedFailure extends AuthorizationFailure {
  const PlanAlreadySubmittedFailure()
    : super('This diet plan has already been submitted for review.');
}

class AuthorizationRequestFailure extends AuthorizationFailure {
  const AuthorizationRequestFailure(
    super.message, {
    required this.host,
    required this.type,
    this.statusCode,
  });

  final String host;
  final DioExceptionType type;
  final int? statusCode;

  bool get isConnectionFailure => const {
    DioExceptionType.connectionError,
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
  }.contains(type);
}

class AuthorizationRepository {
  AuthorizationRepository(this.dio, this.firestore);
  final Dio dio;
  final FirebaseFirestore firestore;
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    if (!AppConfig.hasApiBaseUrl && dio.options.baseUrl.isEmpty) {
      throw const AuthorizationFailure(
        'FitNEP account services are not configured. Contact support.',
      );
    }
    final submittingPlan =
        method == 'PATCH' &&
        path.startsWith('clients/') &&
        path.contains('/diet-plans/') &&
        data?['action'] == 'submit';
    try {
      final response = await dio.request<Object?>(
        path,
        data: data,
        queryParameters: query,
        options: Options(method: method),
      );
      final result = response.data;
      if (result is! Map || result['data'] is! Map) {
        if (submittingPlan) {
          throw const AuthorizationFailure('Could not confirm the submission.');
        }
        throw const FormatException('Invalid account response.');
      }
      return Map<String, dynamic>.from(result['data'] as Map);
    } on DioException catch (error) {
      final failure = error.error is DioException
          ? error.error as DioException
          : error;
      final payload = failure.response?.data;
      final status = failure.response?.statusCode;
      if (status == 409 &&
          payload is Map &&
          payload['code'] == 'plan-already-submitted') {
        throw const PlanAlreadySubmittedFailure();
      }
      if (submittingPlan &&
          (status == null || status == 408 || status >= 500)) {
        throw AuthorizationFailure(switch (failure.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout =>
            'The diet plan submission timed out. Please try again.',
          _ when status == 408 || status == 504 =>
            'The diet plan submission timed out. Please try again.',
          _
              when payload is Map &&
                  payload['code'] == 'plan-submission-unavailable' =>
            'Unable to confirm your diet plan submission. The server could not save it or verify the result. Please try again.',
          _ when status != null => 'Unable to submit your diet plan. The server is temporarily unavailable. Please try again.',
          _ => 'Unable to submit your diet plan. Please check your internet connection and try again.',
        });
      }
      throw AuthorizationRequestFailure(
        switch (status) {
          401 => 'Your session has ended. Please sign in again.',
          403
              when payload is Map &&
                  payload['code'] == 'nutrition-sharing-required' =>
            'Ask the client to enable Share nutrition records in Privacy preferences.',
          403 => 'You do not have permission to access this feature.',
          413 => 'The submitted data is too large.',
          400 || 404 || 409 =>
            payload is Map && payload['error'] is String
                ? payload['error'] as String
                : 'Check the information and try again.',
          _ => connectionFailureMessage(
            error,
            action: path == 'session'
                ? 'verify your session'
                : 'load your account data',
          ),
        },
        host: Uri.tryParse(failure.requestOptions.baseUrl)?.host ?? '',
        type: failure.type,
        statusCode: status,
      );
    }
  }

  Future<FitNepAccount> current() async => FitNepAccount.fromJson(
    Map<String, dynamic>.from((await request('session'))['account'] as Map),
  );
  Stream<FitNepAccount?> watchAccount(String uid) => firestore
      .collection('account_access')
      .doc(uid)
      .snapshots(includeMetadataChanges: true)
      .where(
        (snapshot) =>
            !snapshot.metadata.isFromCache &&
            !snapshot.metadata.hasPendingWrites,
      )
      .asyncMap((snapshot) async {
        // The document is only a notification. Authority always comes from a
        // fresh API request that verifies revocation and the current account.
        return current();
      });
  Future<void> checkPermission(String permission) async {
    await request(
      'authorization/check',
      method: 'POST',
      data: {'permission': permission},
    );
  }

  Future<AssignedClientPage> assignedClients({
    String? search,
    AssignedClientPlanStatus? planStatus,
    String? after,
  }) async {
    final page = await request(
      'clients/assigned',
      query: {
        'limit': '20',
        'search': ?search,
        'plan_status': ?planStatus?.apiValue,
        'after': ?after,
      },
    );
    final next = page['next_cursor'] as String?;
    if (next != null && next == after) {
      throw const AuthorizationFailure('Could not load the next page.');
    }
    return (
      clients: (page['clients'] as List)
          .map(
            (row) =>
                AssignedClient.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList(),
      nextCursor: next,
    );
  }

  Future<List<PlanReviewSummary>> planReviews() async {
    final data = await request('admin/plan-reviews');
    return [
      for (final row in data['reviews'] as List? ?? const [])
        PlanReviewSummary.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<PlanReviewDetail> planReview(String planId) async {
    final data = await request(
      'admin/plan-reviews/${Uri.encodeComponent(planId)}',
    );
    return PlanReviewDetail.fromJson(data);
  }

  Future<PlanDiscussion> planComments(String planId) async {
    final data = await request(
      'diet-plans/${Uri.encodeComponent(planId)}/comments',
    );
    return PlanDiscussion.fromJson(data);
  }

  Future<PlanComment> addPlanComment(
    String planId, {
    required int day,
    String? meal,
    required String body,
  }) async {
    final data = await request(
      'diet-plans/${Uri.encodeComponent(planId)}/comments',
      method: 'POST',
      data: {'day': day, 'meal': ?meal, 'body': body},
    );
    return PlanComment.fromJson(
      Map<String, dynamic>.from(data['comment'] as Map),
    );
  }

  Future<PlanComment> resolvePlanComment(
    String planId,
    String commentId,
  ) async {
    final data = await request(
      'diet-plans/${Uri.encodeComponent(planId)}/comments/${Uri.encodeComponent(commentId)}',
      method: 'PATCH',
      data: {'resolved': true},
    );
    return PlanComment.fromJson(
      Map<String, dynamic>.from(data['comment'] as Map),
    );
  }

  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    final result = <Map<String, dynamic>>[];
    String? after;
    do {
      final page = await request(path, query: {...?query, 'after': ?after});
      result.addAll(
        (page[key] as List).map((row) => Map<String, dynamic>.from(row as Map)),
      );
      final next = page['next_cursor'] as String?;
      if (next == after && next != null) {
        throw const AuthorizationFailure('Could not load the next page.');
      }
      after = next;
    } while (after != null);
    return result;
  }
}
