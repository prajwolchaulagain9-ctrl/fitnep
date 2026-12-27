import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/shared/api_client.dart';
import '../../repo/shared/backend_resolver.dart';

enum ConnectionStatus { online, unreachable, checking }

/// Tracks whether the FitNEP server answered the most recent request, so the
/// app can show one "can't reach FitNEP" banner with a manual retry instead
/// of leaving people looking at a spinner.
///
/// It only observes requests. It never repeats a request itself, so payments
/// and other writes are never sent twice.
class ConnectionStatusController extends Notifier<ConnectionStatus> {
  @override
  ConnectionStatus build() => ConnectionStatus.online;

  void reportSuccess() {
    if (state != ConnectionStatus.online) state = ConnectionStatus.online;
  }

  void reportFailure() {
    if (state == ConnectionStatus.online) {
      state = ConnectionStatus.unreachable;
    }
  }

  /// Asks the server's health check once. Bounded by [timeout] so the user
  /// never waits indefinitely.
  Future<bool> check({
    Duration timeout = const Duration(seconds: 20),
    Future<bool> Function()? probe,
  }) async {
    if (state == ConnectionStatus.checking) return false;
    state = ConnectionStatus.checking;
    final Future<bool> Function() run =
        probe ?? ref.read(connectionProbeProvider);
    var ok = false;
    try {
      ok = await run().timeout(timeout);
    } catch (_) {
      ok = false;
    }
    if (ref.mounted) {
      state = ok ? ConnectionStatus.online : ConnectionStatus.unreachable;
    }
    return ok;
  }
}

/// Asks the server's health check once (bounded by Dio's 15 s timeouts).
/// Tests override this provider.
final connectionProbeProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    final base = await ref.read(backendResolverProvider).resolve();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    try {
      final response = await dio.get<Object?>('${base}healthz');
      final status = response.statusCode ?? 0;
      // An authenticated health route can answer 401/403 while the server is
      // still reachable. Only missing responses and server errors mean offline.
      return status > 0 && status < 500;
    } on DioException {
      return false;
    } finally {
      dio.close(force: true);
    }
  },
);

final connectionStatusProvider =
    NotifierProvider<ConnectionStatusController, ConnectionStatus>(
      ConnectionStatusController.new,
    );

/// Reports each request's outcome to [connectionStatusProvider]. Add it after
/// the [ApiClient] interceptor so it sees the result of automatic read
/// retries rather than the first failed attempt.
class ConnectionStatusInterceptor extends Interceptor {
  ConnectionStatusInterceptor({
    required this.onSuccess,
    required this.onFailure,
  });

  final void Function() onSuccess;
  final void Function() onFailure;

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final status = response.statusCode ?? 0;
    if (status < 500) onSuccess();
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    // An automatic retry attempt that fails is not the final outcome: the
    // [ApiClient] passes the last failure down the original request's chain,
    // where it is reported once. Ignoring the attempts keeps the banner from
    // flashing while a read is still recovering.
    if (err.requestOptions.extra['backend_retry'] == true) {
      handler.next(err);
      return;
    }
    final body = err.response?.data;
    final code = body is Map ? body['code'] : null;
    final storageUnavailable =
        err.response?.statusCode == 503 &&
        (code == 'attachment-storage-unavailable' ||
            code == 'attachment-storage-not-configured');
    if (!storageUnavailable && isRetryableReadFailure(err)) {
      onFailure();
    } else if (err.response != null) {
      // The server answered (for example 403 or 409), so it is reachable.
      onSuccess();
    }
    handler.next(err);
  }
}
