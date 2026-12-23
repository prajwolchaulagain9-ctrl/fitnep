import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/backend_resolver.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _User extends Fake implements User {
  _User(this.token, {this.uid = 'client-1'});
  final String token;
  @override
  final String uid;
  FirebaseAuthException? failure;
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    if (failure != null) throw failure!;
    return token;
  }
}

class _Auth extends Fake implements FirebaseAuth {
  User? user;
  @override
  User? get currentUser => user;
}

class _Adapter implements HttpClientAdapter {
  final headers = <Map<String, dynamic>>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    headers.add(Map.of(options.headers));
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    "Given a local connection failure, when a read request runs, then it recovers on Render",
    () async {
      final auth = _Auth()..user = _User('test-token');
      final resolver = BackendResolver(
        candidates: ['http://local.test/', 'https://render.test/'],
        probe: (_) async => true,
      );
      final adapter = _RoutingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://render.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
        resolveBackend: resolver.resolve,
        backendUnavailable: resolver.unavailable,
      );
      addTearDown(() {
        dio.close(force: true);
        resolver.close();
      });
      await client.dio.get<void>('notifications');
      expect(adapter.hosts, ['local.test', 'render.test']);
    },
  );

  test("Given a failed write or an authorization denial, when a request runs, then a failed write is not replayed and denials do not switch hosts", () async {
    final auth = _Auth()..user = _User('test-token');
    for (final status in [null, 403]) {
      final resolver = BackendResolver(
        candidates: ['http://local.test/', 'https://render.test/'],
        probe: (_) async => true,
      );
      final adapter = _RoutingAdapter(localStatus: status);
      final dio = Dio(BaseOptions(baseUrl: 'https://render.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
        resolveBackend: resolver.resolve,
        backendUnavailable: resolver.unavailable,
      );
      await expectLater(
        status == null
            ? client.dio.post<void>('purchases', data: {'package_id': 'test'})
            : client.dio.get<void>('notifications'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.hosts, ['local.test']);
      dio.close(force: true);
      resolver.close();
    }
  });

  test(
    "Given a pending read, when the signed-in account changes before failover, then the read stops",
    () async {
      final auth = _Auth()..user = _User('first-token');
      var backend = 'http://local.test/';
      final adapter = _RoutingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
        resolveBackend: () async => backend,
        backendUnavailable: (_) {
          auth.user = _User('replacement-token', uid: 'client-2');
          backend = 'https://render.test/';
        },
      );
      await expectLater(
        client.dio.get<void>('notifications'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.hosts, ['local.test']);
    },
  );

  test(
    "Given a Firebase session, when the API makes each request, then it reads the shared current session",
    () async {
      final auth = _Auth()..user = _User('first-token');
      final adapter = _Adapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
      );
      addTearDown(() => dio.close(force: true));
      await client.dio.get<void>('notifications');
      auth.user = _User('new-token');
      await client.dio.get<void>('notifications');
      auth.user = null;
      await client.dio.get<void>('notifications');
      expect(adapter.headers[0]['Authorization'], 'Bearer first-token');
      expect(adapter.headers[1]['Authorization'], 'Bearer new-token');
      expect(adapter.headers[2].containsKey('Authorization'), isFalse);
    },
  );

  test("Given a private upload, when the signed-in account changes, then it cannot be sent under a different account", () async {
    final auth = _Auth()..user = _User('another-token', uid: 'another-client');
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'))
      ..httpClientAdapter = adapter;
    final client = ApiClient(
      tokenStorage: TokenStorage(auth: auth),
      dio: dio,
    );
    addTearDown(() => dio.close(force: true));

    await expectLater(
      client.dio.post<void>(
        'clients/client-1/records/meal-photos/scheduled',
        data: Uint8List.fromList([1, 2, 3]),
        options: Options(extra: {ApiClient.expectedAccountUid: 'client-1'}),
      ),
      throwsA(
        isA<DioException>().having(
          (error) => error.error,
          'cause',
          isA<ApiAccountChanged>(),
        ),
      ),
    );
    expect(adapter.headers, isEmpty);
  });

  test(
    "Given a token refresh fails, when an API request runs, then the request is rejected without sending it",
    () async {
      final auth = _Auth()
        ..user = (_User('expired')
          ..failure = FirebaseAuthException(code: 'user-token-expired'));
      final adapter = _Adapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'))
        ..httpClientAdapter = adapter;
      final client = ApiClient(
        tokenStorage: TokenStorage(auth: auth),
        dio: dio,
      );
      addTearDown(() => dio.close(force: true));
      await expectLater(
        client.dio
            .get<void>('notifications')
            .timeout(const Duration(seconds: 2)),
        throwsA(
          isA<DioException>().having(
            (error) => error.error,
            'cause',
            isA<FirebaseAuthException>(),
          ),
        ),
      );
      expect(adapter.headers, isEmpty);
    },
  );
}

class _RoutingAdapter implements HttpClientAdapter {
  _RoutingAdapter({this.localStatus});
  final int? localStatus;
  final hosts = <String>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    hosts.add(options.uri.host);
    if (options.uri.host == 'local.test') {
      if (localStatus != null) {
        return ResponseBody.fromString('{}', localStatus!);
      }
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}
