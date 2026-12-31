import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fitnep/authentication/data/hosted_session_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements HostedSessionStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int meStatus = 200;
  String? meCode;
  int activityStatus = 200;
  String? activityExpiry;
  bool offlineLogout = false;
  bool failLocal = false;
  void Function()? beforeResponse;
  final id = 'a' * 43;
  final rotated = 'b' * 43;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (failLocal && options.uri.host == 'local.test') {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    beforeResponse?.call();
    final path = options.path;
    if (path == 'sessions/end' && offlineLogout) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
      );
    }
    if (path == 'sessions/me' && meStatus != 200) {
      return ResponseBody.fromString(
        jsonEncode({'code': meCode}),
        meStatus,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (path == 'sessions/activity' && activityStatus != 200) {
      return ResponseBody.fromString(
        '{}',
        activityStatus,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'data': {
          'uid': 'client-a',
          'role': 'client',
          'ready': true,
          'expires_at': path == 'sessions/activity' && activityExpiry != null
              ? activityExpiry
              : '2026-11-22T12:00:00Z',
          if (path == 'sessions/start')
            'session_id': meCode == 'session-authority-changed' ? rotated : id,
        },
      }),
      path == 'sessions/end' ? 204 : 200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Store store;
  late _Adapter adapter;
  late HostedSessionService service;
  HostedIdentity? actor;
  DateTime clock = DateTime.utc(2026, 11, 22);
  setUp(() {
    store = _Store();
    adapter = _Adapter();
    actor = (uid: 'client-a', token: 'synthetic-token', authTime: 1234);
    clock = DateTime.utc(2026, 11, 22);
    final dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'))
      ..httpClientAdapter = adapter;
    service = HostedSessionService(
      identity: () async => actor,
      store: store,
      enabled: true,
      dio: dio,
      now: () => clock,
      onEnded: () async {
        actor = null;
      },
    );
  });
  tearDown(() => service.close());

  // Once the server refuses a session, keeping its saved proof would let the
  // next start look signed in.
  test("Given the server denies an activity check, when the check returns, then the saved-session proof is removed", () async {
    await service.ensure();
    adapter.activityStatus = 403;
    await expectLater(service.humanActivity(), throwsA(isA<DioException>()));
    expect(await service.savedSessionFor('client-a', 1234), isNull);
  });
  // A slow answer for the previous person must not be stored for the next one
  // on the same phone.
  test("Given account switching during a hosted response, when the response returns, then the previous session cannot be persisted", () async {
    adapter.beforeResponse = () {
      actor = (uid: 'client-b', token: 'different-token', authTime: 1235);
    };
    await expectLater(service.ensure(), throwsStateError);
    expect(store.values.containsKey(HostedSessionService.sessionKey), isFalse);
  });
}
