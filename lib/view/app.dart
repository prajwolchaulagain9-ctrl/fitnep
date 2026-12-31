import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/app_constants.dart';
import '../repo/notifications/android_meal_reminders.dart';
import '../repo/shared/firebase_providers.dart';
import '../viewmodel/authentication/authentication_controller.dart';
import '../viewmodel/notifications/meal_reminder_sync.dart';
import '../widgets/ui/fitnep_ui.dart';
import 'authentication/pages/verify_email_page.dart';
import 'authentication/widgets/password_reset_session_observer.dart';
import 'authentication/widgets/hosted_session_gate.dart';
import 'authentication/sign_out_to_welcome.dart';
import '../widgets/app_startup_view.dart';
import 'routes/app_router.dart';
import 'routes/app_routes.dart';
import 'routes/route_access_gate.dart';
import 'client/widgets/saved_plan_fallback.dart';
import 'theme/app_theme.dart';
import '../viewmodel/authorization/account_session.dart';
import '../viewmodel/client/offline_published_plan.dart';
import '../viewmodel/client/meal_photo_queue_controller.dart';
import '../viewmodel/client/weight_queue_controller.dart';
import '../viewmodel/client/client_health_data.dart'
    show scheduleBackgroundSync, cancelBackgroundSync, healthDataSyncProvider;
import '../viewmodel/theme/theme_mode_controller.dart';
import '../viewmodel/shared/connection_status.dart';
import 'shared/connection_banner.dart';

final _messengerKey = GlobalKey<ScaffoldMessengerState>();

class FitNepApp extends ConsumerWidget {
  const FitNepApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (AndroidMealReminders.supported) {
      ref.listen(mealReminderSyncProvider, (_, _) {});
      ref.listen(weightReminderSyncProvider, (_, _) {});
    }
    ref.listen(authenticationControllerProvider, (previous, next) {
      if (!next.isLoading &&
          next.noticeMessage != null &&
          (previous?.isLoading == true ||
              next.noticeMessage != previous?.noticeMessage)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _messengerKey.currentState?.showMessage(next.noticeMessage!);
        });
      }
    });
    ref.listen(authenticationStateProvider, (previous, next) {
      // Cancel background activity synchronization when the user signs out.
      if (previous?.value != null && next.value == null) {
        unawaited(cancelBackgroundSync());
      }
    });
    ref.listen(connectionStatusProvider, (previous, next) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => showConnectionBanner(_messengerKey.currentState, previous, next),
      );
    });

    final authenticationBootstrap = ref.watch(authenticationBootstrapProvider);
    final authenticationState = ref.watch(authenticationStateProvider);
    final verifiedEmailUid = ref.watch(emailVerificationRefreshProvider);
    final passwordChange = ref.watch(staffPasswordChangeRequiredProvider);
    final signedIn = authenticationState.value != null;
    final completingSignIn = ref.watch(
      authenticationControllerProvider.select((action) => action.isLoading),
    );
    final user = authenticationState.asData?.value;
    final accountCheckOffline = canShowSavedPlan(passwordChange.asError?.error);
    if (user != null &&
        !completingSignIn &&
        (passwordChange.asData?.value == false || accountCheckOffline)) {
      final authority = ref.watch(routeSessionProvider);
      final session = authority.asData?.value;
      final verifiedClient =
          session?.role == FitNepRole.client && session?.uid == user.uid;
      // A restart offline can fail the account check before the Meals page mounts.
      // Pending writes are still bound to this account and verified by the server.
      if (verifiedClient ||
          (user.emailVerified && canShowSavedPlan(authority.asError?.error))) {
        ref.watch(mealPhotoQueueSyncProvider(user.uid));
        ref.watch(weightQueueSyncProvider(user.uid));
        ref.watch(healthDataSyncProvider(user.uid));
        // Schedule periodic background activity synchronization for
        // authenticated clients. The work runs every 15 minutes with a
        // network constraint and is canceled on sign-out.
        unawaited(scheduleBackgroundSync(user.uid));
      }
    }
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ref.watch(themeModeProvider),
      themeAnimationDuration:
          MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : AppMotion.theme,
      themeAnimationCurve: AppMotion.easeInOut,
      routerConfig: router,
      builder: (context, child) {
        final path = router.routerDelegate.currentConfiguration.uri.path;
        final submittingForm =
            completingSignIn &&
            (path == AppRoutes.loginPath || path == AppRoutes.signupPath);
        final switchAccount = signedIn
            ? Consumer(
                builder: (context, ref, _) {
                  final action = ref.watch(authenticationControllerProvider);
                  return Column(
                    children: [
                      TextButton(
                        onPressed: action.isLoading
                            ? null
                            : () => signOutToWelcome(
                                context,
                                ref,
                                router: router,
                              ),
                        child: Text(
                          action.isLoading
                              ? 'Please wait…'
                              : 'Use another account',
                        ),
                      ),
                      if (action.errorMessage case final error?)
                        Text(error, textAlign: TextAlign.center),
                    ],
                  );
                },
              )
            : null;
        if (authenticationState.isLoading &&
            verifiedEmailUid != null &&
            verifiedEmailUid == authenticationState.value?.uid) {
          // The theme button's tooltip needs an overlay while routing is gated.
          return Overlay.wrap(
            child: EmailVerificationSuccessPage(recoveryAction: switchAccount),
          );
        }
        if (signedIn &&
            !submittingForm &&
            (authenticationBootstrap.isLoading ||
                authenticationState.isLoading ||
                completingSignIn)) {
          return AppStartupView(recoveryAction: switchAccount);
        }
        if (authenticationBootstrap.hasError || authenticationState.hasError) {
          if (signedIn) {
            return AppStartupView(
              recoveryAction: switchAccount,
              onRetry: () {
                ref.invalidate(firebaseInitializationProvider);
                ref.invalidate(authenticationBootstrapProvider);
                ref.invalidate(authenticationStateProvider);
                ref.invalidate(staffPasswordChangeRequiredProvider);
              },
            );
          }
          // Unauthenticated users can still reach the login page without the
          // backend. Fall through to the router.
        }
        final Widget content;
        if (signedIn && !submittingForm && passwordChange.isLoading) {
          content = AppStartupView(
            loadingLabel: 'Checking your account…',
            recoveryAction: switchAccount,
          );
        } else if (signedIn && !submittingForm && passwordChange.hasError) {
          final connectionCheck = Scaffold(
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FitErrorState(
                        title: 'We couldn’t connect.',
                        message: 'Please check your connection and try again.',
                        onRetry: () =>
                            ref.invalidate(staffPasswordChangeRequiredProvider),
                      ),
                      ?switchAccount,
                    ],
                  ),
                ),
              ),
            ),
          );
          content = canShowSavedPlan(passwordChange.asError?.error)
              ? SavedPlanFallback(
                  accountAction: switchAccount,
                  onReconnect: () {
                    ref.invalidate(staffPasswordChangeRequiredProvider);
                    ref.invalidate(accountSessionProvider);
                    ref.invalidate(routeSessionProvider);
                    router.go(AppRoutes.clientRecords);
                  },
                  child: connectionCheck,
                )
              : connectionCheck;
        } else {
          content = child ?? const AppStartupView();
        }
        return PasswordResetSessionObserver(
          child: HostedSessionObserver(child: content),
        );
      },
    );
  }
}
