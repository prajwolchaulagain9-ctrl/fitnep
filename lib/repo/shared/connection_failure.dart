import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// The different reasons a request can fail without an HTTP response.
enum ConnectionFailureKind { offline, timeout, serverUnavailable, rejected }

/// Keep transient transport failures distinguishable instead of telling the
/// user that every failure is an internet problem.
ConnectionFailureKind connectionFailureKind(DioException error) {
  if (error.response case final response?) {
    return switch (response.statusCode) {
      int code when code >= 500 && code < 600 =>
        ConnectionFailureKind.serverUnavailable,
      _ => ConnectionFailureKind.rejected,
    };
  }
  if (error.error case FirebaseAuthException(:final code)) {
    if (code == 'network-request-failed') return ConnectionFailureKind.offline;
    if (code == 'internal-error') {
      return ConnectionFailureKind.serverUnavailable;
    }
  }
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => ConnectionFailureKind.timeout,
    DioExceptionType.connectionError => ConnectionFailureKind.offline,
    _ => ConnectionFailureKind.rejected,
  };
}

/// A short, accurate sentence for the affected action (for example
/// "load your intake").
String connectionFailureMessage(DioException error, {required String action}) {
  return switch (connectionFailureKind(error)) {
    ConnectionFailureKind.timeout =>
      'FitNEP took too long to respond while trying to $action. Please try again.',
    ConnectionFailureKind.offline =>
      'FitNEP could not be reached while trying to $action. Check your connection and try again.',
    ConnectionFailureKind.serverUnavailable => 'The FitNEP service is temporarily unavailable. Please try again in a moment.',
    ConnectionFailureKind.rejected =>
      'FitNEP could not complete the request. Please try again.',
  };
}
