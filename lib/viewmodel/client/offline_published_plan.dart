import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/authentication/hosted_session_service.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/published_diet_plan_cache.dart';
import '../../repo/shared/connection_failure.dart';
import '../../model/authorization/role_permissions.dart';
import '../authentication/authentication_controller.dart';
import '../authorization/account_session.dart';

bool canShowSavedPlan(Object? error) => switch (error) {
  AuthorizationRequestFailure(:final statusCode, :final isConnectionFailure) =>
    statusCode == null ? isConnectionFailure : statusCode >= 500,
  DioException(:final response, error: final DioException cause)
      when response == null =>
    canShowSavedPlan(cause),
  DioException() =>
    connectionFailureKind(error) != ConnectionFailureKind.rejected,
  FirebaseAuthException(code: 'network-request-failed') ||
  FirebaseFunctionsException(code: 'unavailable' || 'deadline-exceeded') ||
  TimeoutException() => true,
  _ => false,
};

/// A remembered Firebase identity and the exact, previously verified hosted
/// session must still match the copy downloaded by that client.
final offlinePublishedPlanProvider = FutureProvider.autoDispose
    .family<SavedPublishedDietPlan?, String>((ref, uid) async {
      final user = ref.watch(authenticationStateProvider).asData?.value;
      if (user?.uid != uid || user?.emailVerified != true) return null;
      final authority = ref.watch(accountSessionProvider);
      if (authority.asError case final failure?
          when !canShowSavedPlan(failure.error)) {
        return null;
      }
      if (authority.asData?.value case final account?
          when account.id != uid ||
              account.role != FitNepRole.client ||
              !account.isActive) {
        return null;
      }

      final hosted = ref.watch(hostedSessionServiceProvider);
      if (!hosted.enabled) return null;
      final cache = ref.watch(publishedDietPlanCacheProvider);
      try {
        final credential = await user!.getIdTokenResult().timeout(
          const Duration(seconds: 4),
        );
        final authTime = credential.authTime;
        final tokenExpiry = credential.expirationTime;
        if (authTime == null ||
            tokenExpiry == null ||
            credential.token == null ||
            credential.claims?['mustChangePassword'] == true ||
            credential.claims?['must_change_password'] == true ||
            !ref.mounted) {
          return null;
        }
        final session = await hosted
            .savedSessionFor(uid, authTime.millisecondsSinceEpoch ~/ 1000)
            .timeout(const Duration(seconds: 4));
        if (session == null || !ref.mounted) return null;
        final saved = await cache.read(uid).timeout(const Duration(seconds: 4));
        if (saved == null || saved.sessionId != session.id || !ref.mounted) {
          return null;
        }
        final expiry = session.expiresAt.isBefore(tokenExpiry)
            ? session.expiresAt
            : tokenExpiry;
        final now = DateTime.now();
        final remaining = expiry.difference(now);
        if (remaining <= Duration.zero || now.isBefore(saved.savedAt)) {
          return null;
        }
        final timer = Timer(remaining, ref.invalidateSelf);
        ref.onDispose(timer.cancel);
        return saved;
      } catch (_) {
        return null;
      }
    }, retry: (_, _) => null);
