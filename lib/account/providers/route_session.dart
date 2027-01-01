import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/role_permissions.dart';
import '../../authentication/providers/authentication_controller.dart';
import 'account_session.dart';

typedef RouteSession = ({
  String uid,
  FitNepRole? role,
  bool auditRead,
  bool paymentsVerify,
  bool plansReview,
});

extension RouteSessionAuthorization on RouteSession {
  AuthorizationService get authorization => AuthorizationService(
    role,
    auditRead: auditRead,
    paymentsVerify: paymentsVerify,
    plansReview: plansReview,
  );
}

/// Rechecks the live server-owned account whenever its Firestore record changes.
final routeSessionProvider = FutureProvider.autoDispose<RouteSession?>((
  ref,
) async {
  final state = ref.watch(accountSessionProvider);
  if (state.hasError) throw state.error!;
  final account = state.isLoading
      ? await ref.watch(accountSessionProvider.future)
      : state.requireValue;
  if (account == null) {
    final user = ref.read(authenticationStateProvider).value;
    return user == null
        ? null
        : (
            uid: user.uid,
            role: null,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          );
  }
  return (
    uid: account.id,
    role: account.isActive ? account.role : null,
    auditRead: account.isActive && account.auditRead,
    paymentsVerify: account.isActive && account.paymentsVerify,
    plansReview: account.isActive && account.plansReview,
  );
}, retry: (retryCount, error) => null);
