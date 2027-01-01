import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/shared/data/api_client.dart';
import 'package:fitnep/shared/data/backend_resolver.dart';
import 'package:fitnep/shared/data/token_storage.dart';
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
  // Sending a purchase again on another host could charge twice, and a refusal
  // must not be tried elsewhere until some host allows it.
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

  // A photo chosen by one client must never be stored for the person who signs
  // in while it is waiting.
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
