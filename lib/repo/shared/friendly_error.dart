import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../admin/staff_account_repository.dart';
import '../authentication/password_recovery_service.dart';
import '../health_assessment/client_intake_remote_datasource.dart';
import '../notifications/notification_destination_remote_datasource.dart';
import 'connection_failure.dart';

/// Turns any error into a sentence that can be shown to a user.
///
/// The app's own failure types already carry user-facing messages and are
/// shown unchanged. Transport errors get the connection wording from
/// [connectionFailureMessage]. Anything else that looks like a programmer
/// message (`DioException [...]`, `Instance of ...`, `type 'X' is not a
/// subtype ...`) is replaced by a short generic sentence for [action], for
/// example "load your notifications".
String friendlyErrorMessage(Object? error, {String action = 'do that'}) {
  final generic = 'FitNEP could not $action. Please try again.';
  switch (error) {
    case null:
      return generic;
    case DioException(:final error?)
        when error is! DioException && _isUserFacing(error):
      return friendlyErrorMessage(error, action: action);
    case DioException(:final response?):
      return switch (response.statusCode) {
        401 => 'Your session has ended. Please sign in again.',
        403 => 'Your account does not have access to this.',
        404 => 'This item could not be found. It may have been removed.',
        _ => connectionFailureMessage(error, action: action),
      };
    case DioException():
      return connectionFailureMessage(error, action: action);
    case FirebaseAuthException(code: 'network-request-failed'):
      return 'FitNEP could not be reached while trying to $action. '
          'Check your connection and try again.';
    case TimeoutException():
      return 'FitNEP took too long to respond while trying to $action. '
          'Please try again.';
    case StaffAccountFailure(:final message) ||
        RecoveryFailure(:final message) ||
        ClientIntakeException(:final message) ||
        NotificationDestinationException(:final message):
      return _orGeneric(message, generic);
    case StateError(:final message):
      return _orGeneric(message, generic);
    case Exception() || String():
      final text = error.toString();
      return _looksTechnical(text) ? generic : _orGeneric(text, generic);
    default:
      return generic;
  }
}

bool _isUserFacing(Object error) =>
    error is StateError ||
    error is TimeoutException ||
    error is FirebaseAuthException ||
    (error is Exception && !_looksTechnical(error.toString()));

String _orGeneric(String message, String generic) =>
    message.trim().isEmpty ? generic : message.trim();

final _technical = RegExp(
  r'^(Exception|DioException|DioError|Instance of|Bad state|'
  r'FormatException|TimeoutException|SocketException|HttpException|'
  r'ClientException|PlatformException|FirebaseException|RangeError|'
  r'Invalid argument|Null check|NoSuchMethodError|LateInitializationError|'
  r"type '|\[)",
);

bool _looksTechnical(String text) =>
    text.trim().isEmpty || _technical.hasMatch(text.trim());
