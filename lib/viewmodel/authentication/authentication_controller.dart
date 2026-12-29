import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/shared/firebase_providers.dart';
import '../../model/shared/app_config.dart';
import '../../repo/authentication/authentication_service.dart';
import '../../repo/authentication/google_credential_provider.dart';
import '../../repo/authentication/session_preference_store.dart';
import '../../repo/authentication/hosted_session_service.dart';
import '../../repo/authentication/registration_privacy.dart';
import '../../repo/authentication/hosted_auth_client.dart';
import '../../repo/authorization/published_diet_plan_cache.dart';
import '../../model/authentication/registration_consent.dart';
import '../../repo/shared/api_client_provider.dart';

final sessionPreferenceStoreProvider = Provider<SessionPreferenceStore>(
  (ref) => const SecureSessionPreferenceStore(),
);

final googleCredentialProvider = Provider<GoogleCredentialProvider>(
  (ref) => NativeGoogleCredentialProvider(),
);

final googlePasswordSetupProvider = Provider<Future<void> Function()?>((ref) {
  if (!ref.watch(hostedSessionServiceProvider).enabled) return null;
  return () async {
    try {
      final result = await ref.read(hostedAuthRequestProvider)(
        'auth/google/email-password',
        {},
      );
      if (result['email_sent'] == true &&
          result['already_sent'] != true &&
          ref.mounted) {
        ref
            .read(authenticationControllerProvider.notifier)
            .reportNotice(
              'Your temporary password was emailed to you. You can use email login and choose your own password.',
            );
      }
    } on FirebaseFunctionsException {
      if (ref.mounted) {
        ref
            .read(authenticationControllerProvider.notifier)
            .reportNotice(
              'Google sign-in worked, but we couldn’t email your temporary password. Try Google sign-in again to retry delivery.',
            );
      }
    }
  };
});

final authenticationBootstrapProvider = FutureProvider<AuthenticationService>((
  ref,
) async {
  await ref.watch(firebaseInitializationProvider.future);
  final auth = ref.read(firebaseAuthProvider);
  final hostedSession = ref.read(hostedSessionServiceProvider);
  final planCache = ref.read(publishedDietPlanCacheProvider);
  final service = AuthenticationService(
    auth: auth,
    sessionPreferences: ref.read(sessionPreferenceStoreProvider),
    googleCredentials: ref.read(googleCredentialProvider),
    beforeSignOut: () async {
      final uid = auth.currentUser?.uid;
      try {
        await hostedSession.end();
      } finally {
        if (uid != null) await planCache.clear(uid);
      }
    },
    afterGoogleSignIn: ref.read(googlePasswordSetupProvider),
  );
  // The named emulator app has its own session; live Remember Me preferences
  // must not sign out a seeded local-demo account during startup.
  if (!AppConfig.useFirebaseEmulators) await service.restoreSession();
  if (AppConfig.hostedSessionsEnabled) {
    // Network failure keeps pending logout encrypted for a later retry.
    try {
      await hostedSession.reconcileLogout();
    } catch (_) {}
  }
  return service;
}, retry: (retryCount, error) => null);

// Firebase publishes the first Google identity before password delivery refreshes
// its credential. Account/consent requests must wait for that refresh to finish.
final authenticationSettledProvider = FutureProvider<void>((ref) async {
  if (!ref.watch(
    authenticationControllerProvider.select((action) => action.isLoading),
  )) {
    return;
  }
  await Completer<void>().future;
});

final staffPasswordChangeRequiredProvider = FutureProvider<bool>((ref) async {
  await ref.watch(authenticationSettledProvider.future);
  final user = await ref.watch(authenticationStateProvider.future);
  if (user == null) return false;
  if (AppConfig.hostedSessionsEnabled) {
    final cache = ref.read(publishedDietPlanCacheProvider);
    try {
      final response = await ref
          .watch(apiClientProvider)
          .dio
          .get<Map<String, dynamic>>('session')
          .timeout(const Duration(seconds: 65));
      final required =
          (response.data?['data'] as Map?)?['must_change_password'] == true;
      if (required && ref.mounted) unawaited(cache.clear(user.uid));
      return required;
    } on DioException catch (error) {
      final nested = error.error;
      final status =
          error.response?.statusCode ??
          (nested is DioException ? nested.response?.statusCode : null);
      if (ref.mounted && (status == 401 || status == 403)) {
        unawaited(cache.clear(user.uid));
      }
      rethrow;
    }
  }
  final token = await user.getIdTokenResult();
  return token.claims?['mustChangePassword'] == true ||
      token.claims?['must_change_password'] == true;
}, retry: (count, error) => null);

final authenticationStateProvider = StreamProvider<User?>((ref) async* {
  final service = await ref.watch(authenticationBootstrapProvider.future);
  final planCache = ref.read(publishedDietPlanCacheProvider);
  var previousUid = service.auth.currentUser?.uid;
  yield* service.authStateChanges().map((user) {
    if (previousUid case final uid? when uid != user?.uid) {
      unawaited(planCache.clear(uid));
    }
    previousUid = user?.uid;
    return user;
  });
}, retry: (retryCount, error) => null);

final emailVerificationRefreshProvider =
    NotifierProvider<EmailVerificationRefresh, String?>(
      EmailVerificationRefresh.new,
    );

class EmailVerificationRefresh extends Notifier<String?> {
  @override
  String? build() => null;

  Future<bool> refreshAfterConfirmation() async {
    final uid = ref.read(authenticationStateProvider).value?.uid;
    state = uid;
    // Firebase's authStateChanges does not emit when the user is reloaded.
    ref.invalidate(authenticationStateProvider);
    try {
      final user = await ref.read(authenticationStateProvider.future);
      return user != null && user.uid == uid && user.emailVerified;
    } finally {
      if (ref.mounted && state == uid) state = null;
    }
  }
}

enum AuthenticationAction {
  login,
  registration,
  googleLogin,
  googleRegistration,
  signOut,
}

class AuthenticationActionState {
  const AuthenticationActionState({
    this.pendingAction,
    this.errorMessage,
    this.errorCode,
    this.noticeMessage,
  });

  final AuthenticationAction? pendingAction;
  bool get isLoading => pendingAction != null;
  final String? errorMessage;

  /// The Firebase Auth code for a failed action, when known. Network failures
  /// can be retried without retyping the password.
  final String? errorCode;
  final String? noticeMessage;

  bool get isNetworkFailure =>
      errorCode == 'network-request-failed' ||
      errorCode == 'auth-service-unavailable';
}

class AuthenticationController extends Notifier<AuthenticationActionState> {
  @override
  AuthenticationActionState build() => const AuthenticationActionState();

  void reportNotice(String message) {
    state = AuthenticationActionState(
      pendingAction: state.pendingAction,
      noticeMessage: message,
    );
  }

  Future<bool> signIn({
    required String email,
    required String password,
    required bool rememberSession,
  }) => _run(AuthenticationAction.login, (service) async {
    await service.signIn(
      email: email,
      password: password,
      rememberSession: rememberSession,
    );
    return true;
  }, unexpectedError: 'We couldn’t sign you in. Please try again.');

  Future<bool> signOut() async {
    if (state.isLoading) return false;
    state = const AuthenticationActionState(
      pendingAction: AuthenticationAction.signOut,
    );

    try {
      final service = await ref.read(authenticationBootstrapProvider.future);
      await service.signOut();
      if (!ref.mounted) return true;
      ref.invalidate(authenticationStateProvider);
      await ref.read(authenticationStateProvider.future);
      if (ref.mounted) state = const AuthenticationActionState();
      return true;
    } on AuthenticationFailure catch (error) {
      if (ref.mounted) {
        state = AuthenticationActionState(errorMessage: error.message);
      }
      return false;
    } catch (_) {
      if (ref.mounted) {
        state = const AuthenticationActionState(
          errorMessage: 'We couldn’t sign you out. Please try again.',
        );
      }
      return false;
    }
  }

  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
    RegistrationConsent? consent,
  }) async {
    return _run(AuthenticationAction.registration, (service) async {
      final uid = await service.signUp(
        name: name,
        email: email,
        password: password,
      );
      if (uid != null && consent != null && ref.mounted) {
        try {
          await ref
              .read(pendingRegistrationConsentStoreProvider)
              .write(uid, consent);
        } catch (_) {}
      }
      return true;
    });
  }

  Future<bool> signInWithGoogle({
    required bool rememberSession,
    RegistrationConsent? consent,
  }) async {
    final operation = consent == null
        ? AuthenticationAction.googleLogin
        : AuthenticationAction.googleRegistration;
    return _run(operation, (service) async {
      final signedIn = await service.signInWithGoogle(
        rememberSession: rememberSession,
      );
      final uid = service.auth.currentUser?.uid;
      if (signedIn && uid != null && consent != null && ref.mounted) {
        await ref
            .read(pendingRegistrationConsentStoreProvider)
            .write(uid, consent);
        ref.invalidate(registrationAcceptedProvider(uid));
      }
      return signedIn;
    });
  }

  Future<bool> _run(
    AuthenticationAction operation,
    Future<bool> Function(AuthenticationService) action, {
    String unexpectedError = 'We couldn’t complete sign-in. Please try again.',
  }) async {
    if (state.isLoading) return false;
    state = AuthenticationActionState(pendingAction: operation);
    try {
      final service = await ref.read(authenticationBootstrapProvider.future);
      if (!ref.mounted) return false;
      final succeeded = await action(service);
      final uid = succeeded && ref.mounted
          ? service.auth.currentUser?.uid
          : null;
      if (uid != null) await _waitForIdentity(uid);
      if (ref.mounted) {
        state = AuthenticationActionState(noticeMessage: state.noticeMessage);
      }
      return succeeded;
    } on AuthenticationFailure catch (error) {
      if (ref.mounted) {
        state = AuthenticationActionState(
          errorMessage: error.message,
          errorCode: error.code,
        );
      }
    } catch (_) {
      if (ref.mounted) {
        state = AuthenticationActionState(errorMessage: unexpectedError);
      }
    }
    return false;
  }

  Future<void> _waitForIdentity(String uid) async {
    bool published(AsyncValue<User?> value) =>
        value.hasError || value.asData?.value?.uid == uid;
    if (published(ref.read(authenticationStateProvider))) return;

    // A Firebase request can complete before its identity reaches the router.
    final ready = Completer<void>();
    void finish() {
      if (!ready.isCompleted) ready.complete();
    }

    final subscription = ref.listen(authenticationStateProvider, (_, next) {
      if (published(next)) finish();
    }, fireImmediately: true);
    final removeDispose = ref.onDispose(finish);
    try {
      await ready.future;
    } finally {
      if (ref.mounted) {
        subscription.close();
        removeDispose();
      }
    }
  }

  void clearError() {
    if (!state.isLoading && state.errorMessage != null) {
      state = const AuthenticationActionState();
    }
  }
}

final authenticationControllerProvider =
    NotifierProvider<AuthenticationController, AuthenticationActionState>(
      AuthenticationController.new,
    );
