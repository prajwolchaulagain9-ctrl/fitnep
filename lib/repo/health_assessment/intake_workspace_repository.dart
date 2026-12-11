import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';
import '../../model/health_assessment/client_intake_form.dart';
import 'client_intake_remote_datasource.dart';
import '../../model/health_assessment/client_intake_model.dart';

final intakeWorkspaceRepositoryProvider = Provider<IntakeWorkspaceRepository>(
  (ref) => IntakeWorkspaceRepository(ref.watch(apiClientProvider).dio),
);

class IntakeWorkspaceRepository {
  IntakeWorkspaceRepository(this._dio);

  final Dio _dio;
  final _draftWrites = <String, Future<void>>{};

  Future<IntakeFormWorkspace> load(String uid) async {
    await _draftWrites[uid];
    return _requestWorkspace(uid, 'intakes/me/draft');
  }

  Future<IntakeFormWorkspace> saveDraft(String uid, IntakeFormChange change) {
    final request = _requestWorkspace(
      uid,
      'intakes/me/draft',
      method: 'PUT',
      body: _body(uid, change),
    );
    // A new editor opened while a previous editor is saving needs the
    // resulting revision, even when the original route has already closed.
    final settled = request.then<void>((_) {}, onError: (Object _) {});
    _draftWrites[uid] = settled;
    return request.whenComplete(() {
      if (_draftWrites[uid] == settled) _draftWrites.remove(uid);
    });
  }

  Future<IntakeFormWorkspace> submit(
    String uid,
    IntakeFormChange change,
    String requestId,
  ) => _requestWorkspace(
    uid,
    'intakes/me/submit',
    method: 'POST',
    body: {..._body(uid, change), 'request_id': requestId},
  );

  Map<String, Object> _body(String uid, IntakeFormChange change) => {
    'expected_client_id': uid,
    'expected_version': change.version,
    'expected_draft_revision': change.draftRevision,
    'guardian_consent_confirmed': false,
    'answers': change.answers.map((field, value) => MapEntry(field.key, value)),
  };

  Future<IntakeFormWorkspace> _requestWorkspace(
    String uid,
    String path, {
    String method = 'GET',
    Map<String, Object>? body,
  }) async {
    try {
      final response = await _dio.request<Object?>(
        path,
        data: body,
        options: Options(method: method),
      );
      final envelope = response.data;
      if (envelope is! Map || envelope['data'] is! Map) {
        throw const FormatException('Missing intake workspace.');
      }
      final data = envelope['data'] as Map;
      final version = _revision(data['version']);
      final rawAnswers = data['answers'];
      final latest = data['latest'];
      final verified = data['payment_verified'] ?? data['membership_active'];
      final age = data['client_age'];
      if (data['client_id'] != uid ||
          rawAnswers is! Map ||
          (verified != null && verified is! bool) ||
          (age != null && (age is! int || age < 0)) ||
          (data['profile_ready'] != null && data['profile_ready'] is! bool) ||
          (version == 0 ? latest != null : latest is! Map)) {
        throw const FormatException('Invalid intake workspace.');
      }
      final answers = <IntakeField, String>{};
      for (final field in IntakeField.values) {
        if (!rawAnswers.containsKey(field.key)) continue;
        final value = rawAnswers[field.key];
        if (value is! String) {
          throw const FormatException('Invalid intake answer.');
        }
        answers[field] = value;
      }
      final submitted = latest is Map
          ? ClientIntakeModel.fromJson(
              Map<String, dynamic>.from(latest),
              requestedClientId: uid,
            )
          : null;
      if (submitted != null && submitted.version != version) {
        throw const FormatException('Mismatched submitted version.');
      }
      return IntakeFormWorkspace(
        answers: Map.unmodifiable(answers),
        version: version,
        draftRevision: _revision(data['draft_revision']),
        profileReady: data['profile_ready'] as bool?,
        paymentVerified: verified as bool? ?? true,
        clientAge: age as int?,
        latest: submitted,
      );
    } on DioException catch (error) {
      throw intakeWorkspaceError(error);
    } on FormatException {
      throw const ClientIntakeException(
        ClientIntakeFailure.invalidData,
        'Could not read your saved intake. Please try again.',
      );
    }
  }
}

int _revision(Object? value) {
  if (value is int && value >= 0) return value;
  throw const FormatException('Invalid intake revision.');
}

ClientIntakeException intakeWorkspaceError(DioException error) {
  final response = error.response?.data;
  final detail = response is Map && response['error'] is String
      ? response['error'] as String
      : null;
  final status = error.response?.statusCode;
  if (status == null) {
    final kind = connectionFailureKind(error);
    return ClientIntakeException(
      kind == ConnectionFailureKind.serverUnavailable
          ? ClientIntakeFailure.server
          : ClientIntakeFailure.network,
      connectionFailureMessage(error, action: 'load or save your intake'),
    );
  }
  return switch (status) {
    400 => ClientIntakeException(
      ClientIntakeFailure.invalidRequest,
      detail ?? 'Check your intake answers.',
    ),
    401 => const ClientIntakeException(
      ClientIntakeFailure.unauthorized,
      'Your session ended. Please sign in again.',
    ),
    403 => const ClientIntakeException(
      ClientIntakeFailure.forbidden,
      'You do not have access to this intake.',
    ),
    404 => const ClientIntakeException(
      ClientIntakeFailure.notFound,
      'The intake is unavailable.',
    ),
    409 => ClientIntakeException(
      ClientIntakeFailure.conflict,
      detail ?? 'Your saved intake has changed.',
    ),
    502 || 503 || 504 => const ClientIntakeException(
      ClientIntakeFailure.server,
      'The intake service is temporarily unavailable. Please try again in a moment.',
    ),
    _ => const ClientIntakeException(
      ClientIntakeFailure.server,
      'The intake service is temporarily unavailable.',
    ),
  };
}
