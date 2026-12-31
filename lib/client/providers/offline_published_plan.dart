import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authentication/data/hosted_session_service.dart';
import '../../shared/data/authorization_repository.dart';
import '../../nutrition/data/published_diet_plan_cache.dart';
import '../../shared/data/connection_failure.dart';
import '../../account/models/role_permissions.dart';
import '../../authentication/providers/authentication_controller.dart';
import '../../account/providers/account_session.dart';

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

/// Offline access expires with the previously verified client session.
final offlineClientSessionProvider = FutureProvider.autoDispose
    .family<({String id, DateTime expiresAt})?, String>((ref, uid) async {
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
        final expiry = session.expiresAt.isBefore(tokenExpiry)
            ? session.expiresAt
            : tokenExpiry;
        final remaining = expiry.difference(DateTime.now());
        if (remaining <= Duration.zero) return null;
        final timer = Timer(remaining, ref.invalidateSelf);
        ref.onDispose(timer.cancel);
        return (id: session.id, expiresAt: expiry);
      } catch (_) {
        return null;
      }
    }, retry: (_, _) => null);

final offlinePublishedPlanProvider = FutureProvider.autoDispose
    .family<SavedPublishedDietPlan?, String>((ref, uid) async {
      final cache = ref.watch(publishedDietPlanCacheProvider);
      final session = await ref.watch(offlineClientSessionProvider(uid).future);
      if (session == null || !ref.mounted) return null;
      try {
        final saved = await cache.read(uid).timeout(const Duration(seconds: 4));
        final now = DateTime.now();
        if (saved == null ||
            saved.sessionId != session.id ||
            now.isBefore(saved.savedAt) ||
            !now.isBefore(session.expiresAt) ||
            !ref.mounted) {
          return null;
        }
        return saved;
      } catch (_) {
        return null;
      }
    }, retry: (_, _) => null);
