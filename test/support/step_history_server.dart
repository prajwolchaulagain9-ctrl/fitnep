import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// The step-history routes in the shape of the real API, for tests only. Every
/// request that really left the app is in [requests].
class StepHistoryServer implements HttpClientAdapter {
  StepHistoryServer({this.uid = 'client'});

  final String uid;
  final requests = <RequestOptions>[];

  /// Saved totals by Nepal date. A date without one is missing.
  final steps = <String, int>{};
  final unfinished = <String>{};
  String today = '2026-12-29';

  /// The client's step goal. Its route is refused without one.
  int? goalSteps;

  /// The status and code of the next answers, one per request.
  final refusals = <(int, String)>[];

  /// Like [refusals], for the next `DELETE` only.
  (int, String)? refuseDelete;

  /// Fails these requests ("DELETE", "GET", "POST") without an answer. A lost
  /// `DELETE` is still carried out, like an answer lost on the way back.
  final lost = <String>[];

  /// Replaces the answer of the next request.
  Object? nextAnswer;

  /// Requests wait for it when set.
  Completer<void>? gate;

  static const sessionId = 'deletion-session';

  List<String> get log => [
    for (final request in requests) '${request.method} ${request.uri.path}',
  ];

  Dio client() =>
      Dio(BaseOptions(baseUrl: 'https://api.test/'))..httpClientAdapter = this;

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await gate?.future;
    if (refusals.isNotEmpty) {
      final (status, code) = refusals.removeAt(0);
      return _json(status, {'code': code, 'error': 'Refused.'});
    }
    if (refuseDelete case (final status, final code)?
        when options.method == 'DELETE') {
      refuseDelete = null;
      return _json(status, {'code': code, 'error': 'Refused.'});
    }
    if (options.method == 'DELETE') steps.clear();
    if (lost.remove(options.method)) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    }
    if (nextAnswer case final answer?) {
      nextAnswer = null;
      return _json(200, {'data': answer});
    }
    return switch ((options.method, options.uri.path)) {
      ('POST', '/sessions/step-history-deletion') => _json(200, {
        'data': {
          'uid': uid,
          'session_id': sessionId,
          'scope': 'delete_step_history',
          'expires_at': '2026-12-29T10:05:00.000Z',
        },
      }),
      ('DELETE', final path) when path == '/clients/$uid/activity-days' =>
        _json(200, {
          'data': {'deleted': true, 'deleted_days': 1},
        }),
      ('PUT', final path) when path == '/clients/$uid/activity-days' => _json(
        200,
        {'data': _save(options.data as Map<String, dynamic>)},
      ),
      ('GET', final path) when path == '/clients/$uid/activity-days' => _json(
        200,
        {'data': _history(options.uri.queryParameters)},
      ),
      ('GET', final path)
          when path == '/clients/$uid/step-goal' && goalSteps != null =>
        _json(200, {
          'data': {'today': today, 'goal_steps': goalSteps, 'revision': 1},
        }),
      _ => _json(403, {'code': 'permission-denied', 'error': 'Refused.'}),
    };
  }

  /// The bodies of the uploads that reached the server.
  List<Map<String, dynamic>> get uploads => [
    for (final request in requests)
      if (request.method == 'PUT') request.data as Map<String, dynamic>,
  ];

  Map<String, Object?> _save(Map<String, dynamic> body) {
    final days = (body['days'] as List).cast<Map<String, Object?>>();
    for (final day in days) {
      steps[day['date']! as String] = day['steps']! as int;
    }
    return {
      'today': today,
      'days': [
        for (final day in days)
          {
            'date': day['date'],
            'steps': day['steps'],
            'in_progress': day['date'] == today,
            'complete': day['date'] != today,
            'status': 'saved',
          },
      ],
    };
  }

  Map<String, Object?> _history(Map<String, String> query) {
    final to = DateTime.parse('${query['to']}T00:00:00Z');
    final days = <Map<String, Object?>>[];
    for (
      var day = DateTime.parse('${query['from']}T00:00:00Z');
      !day.isAfter(to);
      day = day.add(const Duration(days: 1))
    ) {
      final date = day.toIso8601String().substring(0, 10);
      days.add({
        'date': date,
        'steps': steps[date],
        'in_progress': date == today,
        'complete':
            steps[date] != null && date != today && !unfinished.contains(date),
      });
    }
    return {'today': today, ...query, 'days': days};
  }

  @override
  void close({bool force = false}) {}
}
