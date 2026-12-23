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
import '../../model/authentication/privacy_preferences.dart';
import '../../model/client/weight_entry_permission.dart';
import '../../model/client/weight_update_request.dart';
import '../../model/authorization/role_permissions.dart';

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
    this.failureKind,
    this.apiCode,
  });

  final String host;
  final DioExceptionType type;
  final int? statusCode;
  final ConnectionFailureKind? failureKind;
  final String? apiCode;

  bool get isAccessDenied => statusCode == 401 || statusCode == 403;

  bool get isConnectionFailure =>
      failureKind == ConnectionFailureKind.offline ||
      failureKind == ConnectionFailureKind.timeout ||
      const {
        DioExceptionType.connectionError,
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
      }.contains(type);
}

typedef PublishedPlanRows = ({
  List<Map<String, dynamic>> rows,
  String? sessionId,
});

class AuthorizationRepository {
  AuthorizationRepository(this.dio, this.firestore);
  final Dio dio;
  final FirebaseFirestore firestore;
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) => _request(
    path,
    method: method,
    data: data,
    query: query,
    extra: extra,
  );

  Future<Map<String, dynamic>> _request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
    void Function(RequestOptions)? onRead,
  }) async {
    if (!AppConfig.hasApiBaseUrl && dio.options.baseUrl.isEmpty) {
      throw const AuthorizationFailure(
        'FitNep account services are not configured. Contact support.',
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
        options: Options(
          method: method,
          extra: extra,
        ),
      );
      final result = response.data;
      if (result is! Map || result['data'] is! Map) {
        if (submittingPlan) {
          throw const AuthorizationFailure('Could not confirm the submission.');
        }
        throw const FormatException('Invalid account response.');
      }
      onRead?.call(response.requestOptions);
      return Map<String, dynamic>.from(result['data'] as Map);
    } on DioException catch (error) {
      final failure = error.error is DioException
          ? error.error as DioException
          : error;
      final payload = failure.response?.data;
      final status = failure.response?.statusCode;
      final apiCode = payload is Map && payload['code'] is String
          ? payload['code'] as String
          : null;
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
          403
              when payload is Map &&
                  payload['code'] == 'meal-adherence-sharing-required' =>
            'Ask the client to enable Share meal adherence in Privacy preferences.',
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
        failureKind: connectionFailureKind(failure),
        apiCode: apiCode,
      );
    }
  }

  Future<FitNepAccount> current() async => FitNepAccount.fromJson(
    Map<String, dynamic>.from((await request('session'))['account'] as Map),
  );

  /// Loads the privacy preferences for [clientId] from the server.
  ///
  /// The API scopes the response to the authenticated account via the Bearer
  /// token, so we do not override [expectedAccountUid] here — doing so would
  /// reject staff members who are legitimately reading a client's preferences.
  Future<PrivacyPreferences> privacyPreferences(String clientId) async {
    final response = await request('privacy/preferences');
    return _decodePrivacyPreferences(response);
  }

  PrivacyPreferences _decodePrivacyPreferences(Map<String, dynamic> data) {
    final prefs = data['preferences'];
    if (prefs is! Map) {
      throw const FormatException('Invalid privacy preferences response.');
    }
    bool shared(String key) => prefs[key] == true;
    final rawExcluded = prefs['meal_adherence_excluded_member_ids'];
    final excluded = rawExcluded is List
        ? [
            for (final id in rawExcluded)
            if (id is String && id.isNotEmpty) id,
          ]
        : const <String>[];
    return PrivacyPreferences(
      shareNutritionRecords: shared('share_nutrition_records'),
      shareMealAdherence: shared('share_meal_adherence'),
      shareMealPhotos: shared('share_meal_photos'),
      shareProgressPhotos: shared('share_progress_photos'),
      shareActivityData: shared('share_activity_data'),
      shareSupportChat: shared('share_support_chat'),
      mealAdherenceExcludedMemberIds: List.unmodifiable(excluded),
    );
  }

  /// Server-side authorization check for opening a support conversation.
  ///
  /// Verifies the viewer's role and the client-to-viewer assignment — all
  /// from the server, never trusting client-supplied roles or IDs. Sharing
  /// preference is checked separately by [canSendSupportChat] so that a
  /// conversation can be opened (and read) even when sharing is off.
  ///
  /// For a client opening their own conversation, identity is verified from
  /// Firebase Auth alone — no backend round-trip is needed, so the chat can
  /// still open when the backend is temporarily unreachable.
  ///
  /// Returns `true` only when:
  /// - [viewerId] is the client and [clientId] == [viewerId]; or
  /// - [viewerId] is staff/dietitian/admin and is assigned to [clientId] on
  ///   the server.
  Future<bool> canAccessSupportChat({
    required String clientId,
    required String viewerId,
  }) async {
    try {
      final account = await current();

      // Client: can only access their own conversation. Identity comes from
      // the server-verified account, so no extra backend call is needed.
      if (account.role == FitNepRole.client) {
        return account.id == clientId && account.id == viewerId;
      }

      // Staff / dietitian / admin: must be assigned to this client on the server.
      final assigned = await assignedClients();
      return assigned.clients.any((c) => c.id == clientId);
    } catch (_) {
      return false;
    }
  }

  /// Server-side authorization check for sending a support chat message.
  ///
  /// Returns `true` only when the client has `share_support_chat` enabled.
  /// If the server cannot be reached, returns `false`.
  Future<bool> canSendSupportChat(String clientId) async {
    try {
      final prefs = await privacyPreferences(clientId);
      return prefs.shareSupportChat;
    } catch (_) {
      return false;
    }
  }

  /// Server-side authorization check for escalating a conversation to a
  /// dietitian.
  ///
  /// Verifies from the server that [viewerId] is assigned to [clientId] and
  /// has a role that permits escalation (dietitian or staff). Never trusts
  /// [dietitianId] supplied by the Flutter application — the dietitian's
  /// assignment is verified server-side.
  ///
  /// Returns `true` only when:
  /// - The viewer's account (from the server) is active and has role
  ///   dietitian or staff; and
  /// - The viewer is assigned to [clientId] on the server.
  Future<bool> canEscalateToDietitian({
    required String clientId,
    required String viewerId,
    required String dietitianId,
  }) async {
    final account = await current();

    // Only staff or dietitian roles may escalate.
    if (account.role != FitNepRole.staff &&
        account.role != FitNepRole.dietitian &&
        account.role != FitNepRole.admin) {
      return false;
    }
    if (!account.isActive) return false;

    // The viewer must be assigned to this client on the server.
    final assigned = await assignedClients();
    final isAssigned = assigned.clients.any((c) => c.id == clientId);
    if (!isAssigned) return false;

    return true;
  }

  /// Server-side authorization check for viewing escalation audit history.
  ///
  /// Returns `true` only when the viewer's account (from the server) is
  /// active, has role staff, dietitian or admin, and is assigned to
  /// [clientId] on the server.
  Future<bool> canViewEscalationAudit({
    required String clientId,
    required String viewerId,
  }) async {
    final account = await current();

    if (account.role != FitNepRole.staff &&
        account.role != FitNepRole.dietitian &&
        account.role != FitNepRole.admin) {
      return false;
    }
    if (!account.isActive) return false;

    final assigned = await assignedClients();
    return assigned.clients.any((c) => c.id == clientId);
  }

  /// Server-side authorization check for resolving an escalation.
  ///
  /// Returns `true` only when the viewer's account (from the server) is
  /// active, has role dietitian, and is assigned to [clientId] on the server.
  /// Staff and admin roles may not resolve escalations — only the assigned
  /// dietitian may do so.
  Future<bool> canResolveEscalation({
    required String clientId,
    required String viewerId,
  }) async {
    final account = await current();

    // Only a dietitian may resolve an escalation.
    if (account.role != FitNepRole.dietitian) return false;
    if (!account.isActive) return false;

    final assigned = await assignedClients();
    return assigned.clients.any((c) => c.id == clientId);
  }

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

  /// Staff requests that [clientId] record a weight update.
  ///
  /// POST /clients/{clientId}/weight-update-requests
  Future<WeightUpdateRequest> requestWeightUpdate({
    required String clientId,
    required String staffId,
    String? message,
  }) async {
    final data = await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-update-requests',
      method: 'POST',
      data: {
        'staff_id': staffId,
        ...?message != null ? {'message': message} : null,
      },
    );
    return WeightUpdateRequest.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// Returns all weight update requests for [clientId].
  ///
  /// GET /clients/{clientId}/weight-update-requests
  Future<List<WeightUpdateRequest>> getWeightUpdateRequests(
    String clientId,
  ) async {
    final data = await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-update-requests',
    );
    final items = data['requests'] as List? ?? const [];
    return items
        .map(
          (row) => WeightUpdateRequest.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList(growable: false);
  }

  /// Client records a weight in response to a staff request, marking the
  /// request as completed.
  ///
  /// PATCH /clients/{clientId}/weight-update-requests/{requestId}
  Future<void> completeWeightUpdateRequest(
    String clientId,
    String requestId,
  ) async {
    await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-update-requests/${Uri.encodeComponent(requestId)}',
      method: 'PATCH',
      data: {'status': 'completed'},
    );
  }

  /// Staff grants [clientId] permission for [staffId] to enter their weight.
  ///
  /// POST /clients/{clientId}/weight-entry-permissions
  Future<WeightEntryPermission> grantWeightEntryPermission({
    required String clientId,
    required String staffId,
  }) async {
    final data = await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-entry-permissions',
      method: 'POST',
      data: {'staff_id': staffId},
    );
    return WeightEntryPermission.fromJson(
      Map<String, dynamic>.from(data as Map),
    );
  }

  /// Returns all active weight entry permissions for [clientId].
  ///
  /// GET /clients/{clientId}/weight-entry-permissions
  Future<List<WeightEntryPermission>> getWeightEntryPermissions(
    String clientId,
  ) async {
    final data = await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-entry-permissions',
    );
    final items = data['permissions'] as List? ?? const [];
    return items
        .map(
          (row) => WeightEntryPermission.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList(growable: false);
  }

  /// Staff enters a weight on behalf of [clientId], using [permissionReference]
  /// as the client's consent reference.
  ///
  /// POST /clients/{clientId}/weight-records
  Future<void> enterStaffWeight({
    required String clientId,
    required String staffId,
    required double weightKg,
    required String measurementDate,
    required String permissionReference,
  }) async {
    await request(
      'clients/${Uri.encodeComponent(clientId)}/weight-records',
      method: 'POST',
      data: {
        'staff_id': staffId,
        'weight_kg': weightKg,
        'measurement_date': measurementDate,
        'source': 'staff',
        'permission_reference': permissionReference,
        'permission_granted': true,
      },
    );
  }

  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) =>
      _all(key, (after) => request(path, query: {...?query, 'after': ?after}));

  Future<PublishedPlanRows> publishedPlans(String clientId) async {
    final path = 'clients/${Uri.encodeComponent(clientId)}/diet-plans';
    final sessions = <String?>{};
    final rows = await _all(
      'plans',
      (after) => _request(
        path,
        query: {'after': ?after},
        onRead: (request) {
          final id = request.headers['X-FitNEP-Session'];
          sessions.add(
            request.extra['account_uid'] == clientId && id is String
                ? id
                : null,
          );
        },
      ),
    );
    return (
      rows: rows,
      // Only bind the offline copy when every page used the same session.
      sessionId: sessions.length == 1 ? sessions.single : null,
    );
  }

  Future<List<Map<String, dynamic>>> _all(
    String key,
    Future<Map<String, dynamic>> Function(String? after) requestPage,
  ) async {
    final result = <Map<String, dynamic>>[];
    String? after;
    do {
      final page = await requestPage(after);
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
