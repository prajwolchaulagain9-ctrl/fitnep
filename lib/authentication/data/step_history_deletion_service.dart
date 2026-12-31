import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../client/models/step_history.dart';
import '../../shared/data/backend_resolver.dart';
import 'hosted_session_service.dart';

final stepHistoryDeletionServiceProvider = Provider<StepHistoryDeletionService>(
  (ref) {
    final service = StepHistoryDeletionService(
      identity: ref.watch(hostedSessionServiceProvider).identity,
      resolver: ref.watch(backendResolverProvider),
    );
    ref.onDispose(service.close);
    return service;
  },
);

/// Lets a client who has not accepted the current privacy policy delete their
/// own step history, and nothing else (`functions/README.md`, Deletion without
/// accepting the policy).
///
/// It has its own [Dio], because `ApiClient` would first start a normal
/// session, which the server refuses here. The deletion-only session lives in
/// [deleteOwnHistory] alone: it is never stored, logged or sent anywhere else.
/// Asking again within its five minutes returns the same one, so every try can
/// simply start over.
class StepHistoryDeletionService {
  StepHistoryDeletionService({
    required this.identity,
    required this.resolver,
    Dio? dio,
  }) : dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 25),
               sendTimeout: const Duration(seconds: 25),
               receiveTimeout: const Duration(seconds: 25),
               headers: const {'Accept': 'application/json'},
             ),
           );

  /// Reads the Firebase sign-in only; it starts no session.
  final HostedIdentityReader identity;
  final BackendResolver resolver;
  final Dio dio;

  static const sessionHeader = 'X-FitNEP-Deletion-Session';

  /// [uid] is the account the page was opened for. Nothing is sent when
  /// someone else is signed in by now. Completes only when the server confirms
  /// the deletion.
  Future<void> deleteOwnHistory(String uid) async {
    try {
      final actor = await _requireSignedIn(uid);
      final baseUrl = await resolver.resolve();
      final session = await _send(
        'POST',
        baseUrl,
        'sessions/step-history-deletion',
        token: actor.token,
      );
      final id = session['session_id'];
      if (session['uid'] != actor.uid ||
          session['scope'] != 'delete_step_history' ||
          id is! String ||
          id.isEmpty) {
        throw const FormatException('Invalid deletion session.');
      }
      if ((await _requireSignedIn(uid)).authTime != actor.authTime) {
        throw const StepHistoryDeletionFailure(
          StepHistoryDeletionProblem.signInAgain,
        );
      }
      final result = await _send(
        'DELETE',
        baseUrl,
        'clients/${Uri.encodeComponent(actor.uid)}/activity-days',
        token: actor.token,
        sessionId: id,
      );
      if (result['deleted'] != true) {
        throw const FormatException('Unconfirmed deletion.');
      }
    } on StepHistoryDeletionFailure {
      rethrow;
    } on DioException catch (error) {
      if (isBackendConnectionFailure(error)) {
        resolver.unavailable(error.requestOptions.baseUrl);
      }
      throw StepHistoryDeletionFailure.fromStatus(error.response?.statusCode);
    } on Exception {
      // No connection to read the sign-in, or an answer that confirms nothing.
      throw const StepHistoryDeletionFailure(
        StepHistoryDeletionProblem.unconfirmed,
      );
    }
  }

  Future<HostedIdentity> _requireSignedIn(String uid) async {
    final actor = await identity();
    if (actor == null || actor.uid != uid) {
      throw const StepHistoryDeletionFailure(
        StepHistoryDeletionProblem.signInAgain,
      );
    }
    return actor;
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String baseUrl,
    String path, {
    required String token,
    String? sessionId,
  }) async {
    final response = await dio.fetch<Object?>(
      Options(
        method: method,
        headers: {'Authorization': 'Bearer $token', sessionHeader: ?sessionId},
      ).compose(
        dio.options.copyWith(baseUrl: baseUrl),
        path,
        data: method == 'POST' ? <String, Object>{} : null,
      ),
    );
    if (response.data case {'data': final Map<dynamic, dynamic> data}) {
      return Map<String, dynamic>.from(data);
    }
    throw const FormatException('Invalid deletion response.');
  }

  void close() => dio.close();
}
