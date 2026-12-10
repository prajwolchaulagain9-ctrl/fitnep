import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../model/shared/app_config.dart';
import 'token_storage.dart';
import 'backend_resolver.dart';

/// Waits before each automatic retry of a failed read. Writes are never
/// retried automatically.
const readRetryDelays = [
  Duration(milliseconds: 400),
  Duration(milliseconds: 1600),
];

/// Only connection failures and gateway errors are worth repeating.
bool isRetryableReadFailure(DioException error) {
  final status = error.response?.statusCode;
  return isBackendConnectionFailure(error) ||
      status == 502 ||
      status == 503 ||
      status == 504;
}

class ApiAccountChanged implements Exception {
  const ApiAccountChanged();
}

class ApiClient {
  static const expectedAccountUid = 'expected_account_uid';

  final Dio dio;

  ApiClient({
    required TokenStorage tokenStorage,
    Dio? dio,
    VoidCallback? onPermissionDenied,
    Future<String?> Function()? sessionId,
    VoidCallback? onSessionEnded,
    Future<void> Function()? prepareAccountRequest,
    Future<String> Function()? resolveBackend,
    void Function(String)? backendUnavailable,
  }) : dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: AppConfig.apiBaseUrl,
               connectTimeout: const Duration(seconds: 15),
               sendTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 15),
               headers: const {'Accept': 'application/json'},
             ),
           ) {
    this.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            final owner = tokenStorage.currentUid;
            final expectedOwner = options.extra[expectedAccountUid];
            if (expectedOwner != null && expectedOwner != owner) {
              throw const ApiAccountChanged();
            }
            final retry = options.extra['backend_retry'] == true;
            if (retry && options.extra['account_uid'] != owner) {
              throw StateError('The signed-in account changed.');
            }
            if (options.path == 'session' || options.path.startsWith('auth/')) {
              await prepareAccountRequest?.call();
            }
            if (resolveBackend != null) {
              options.baseUrl = await resolveBackend();
            }
            final token = await tokenStorage.readAccessToken().timeout(
              const Duration(seconds: 15),
            );
            final bearer = token == null || token.trim().isEmpty
                ? null
                : 'Bearer ${token.trim()}';
            if (retry &&
                owner == null &&
                options.headers['Authorization'] != bearer) {
              throw StateError('The signed-in account changed.');
            }
            if (bearer != null) options.headers['Authorization'] = bearer;
            if (options.path != 'session' &&
                !options.path.startsWith('auth/') &&
                !options.path.startsWith('sessions/')) {
              final id = await sessionId?.call();
              if (retry && options.headers['X-FitNEP-Session'] != id) {
                throw StateError('The platform session changed.');
              }
              if (id != null) options.headers['X-FitNEP-Session'] = id;
            }
            if (tokenStorage.currentUid != owner) {
              if (expectedOwner != null) throw const ApiAccountChanged();
              throw StateError('The signed-in account changed.');
            }
            options.extra['account_uid'] = owner;
            handler.next(options);
          } on TimeoutException catch (error) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
                error: error,
              ),
            );
          } catch (error) {
            handler.reject(DioException(requestOptions: options, error: error));
          }
        },
        onError: (error, handler) async {
          final status = error.response?.statusCode;
          final serverUnavailable =
              status == 502 || status == 503 || status == 504;
          final connectionFailure = isBackendConnectionFailure(error);
          if ((connectionFailure || serverUnavailable) &&
              resolveBackend != null) {
            if (connectionFailure) {
              backendUnavailable?.call(error.requestOptions.baseUrl);
            }
            // A phone on USB forwarding can drop a request when the link
            // reconnects, and the hosted server can be waking up. Retry
            // idempotent reads a limited number of times with growing delays
            // (worst case about 3 x 15 s plus 2 s), never writes, so payments
            // and submissions are never sent twice.
            if (const {'GET', 'HEAD'}.contains(error.requestOptions.method) &&
                error.requestOptions.extra['backend_retry'] != true) {
              var lastError = error;
              for (final delay in readRetryDelays) {
                await Future<void>.delayed(delay);
                try {
                  final response = await this.dio.fetch<Object?>(
                    error.requestOptions.copyWith(
                      extra: {
                        ...error.requestOptions.extra,
                        'backend_retry': true,
                      },
                    ),
                  );
                  handler.resolve(response);
                  return;
                } on DioException catch (retryError) {
                  lastError = retryError;
                  if (!isRetryableReadFailure(retryError)) break;
                }
              }
              // Report the last failure against the original request, so
              // later interceptors see one final outcome, not an attempt.
              handler.next(
                lastError.copyWith(requestOptions: error.requestOptions),
              );
              return;
            }
          }
          if (error.response?.statusCode == 403 &&
              error.requestOptions.path != 'session' &&
              !error.requestOptions.path.startsWith('auth/')) {
            onPermissionDenied?.call();
          }
          if (error.response?.statusCode == 401) onSessionEnded?.call();
          handler.next(error);
        },
      ),
    );
  }
}
