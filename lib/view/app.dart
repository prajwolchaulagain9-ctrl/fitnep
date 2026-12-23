import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/app_constants.dart';
import '../repo/notifications/android_meal_reminders.dart';
import '../repo/shared/firebase_providers.dart';
import '../viewmodel/authentication/authentication_controller.dart';
import '../viewmodel/notifications/meal_reminder_sync.dart';
import '../widgets/ui/fitnep_ui.dart';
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
import '../viewmodel/theme/theme_mode_controller.dart';
import '../viewmodel/shared/connection_status.dart';
import 'shared/connection_banner.dart';
import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:go_router/go_router.dart';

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
    ref.listen(connectionStatusProvider, (previous, next) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => showConnectionBanner(_messengerKey.currentState, previous, next),
      );
    });

    // --- FCM token registration on sign-in and token refresh ---
    // Register the device token when a user signs in or switches accounts.
    ref.listen(authenticationStateProvider, (previous, next) {
      final previousUid = previous?.value?.uid;
      final nextUid = next.value?.uid;
      if (previousUid != nextUid && nextUid != null) {
        unawaited(registerFcmToken(nextUid));
      }
    });

    // Re-register when Firebase generates a new token (install, expiry, etc.).
    ref.listen(fcmTokenRefreshProvider, (previous, next) {
      final token = next.value;
      final currentUser = ref.read(authenticationStateProvider).value;
      if (currentUser != null && token != null && token.isNotEmpty) {
        unawaited(registerFcmToken(currentUser.uid));
      }
    });

    // Handle notification taps when the app is in the background or open.
    ref.listen(fcmMessageOpenedProvider, (previous, next) {
      final message = next.value;
      if (message != null) {
        _handleEscalationNotification(context, ref, message.data);
      }
    });

    // Handle notification tap when the app was completely terminated
    // (cold start). Best-effort: processing happens once the router is ready.
    unawaited(_processInitialNotification(context, ref));
    final authenticationBootstrap = ref.watch(authenticationBootstrapProvider);
    final authenticationState = ref.watch(authenticationStateProvider);
    final passwordChange = ref.watch(staffPasswordChangeRequiredProvider);
    final signedIn = authenticationState.value != null;
    final completingSignIn = ref
        .watch(authenticationControllerProvider)
        .isLoading;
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
          : AppMotion.fast,
      themeAnimationCurve: Curves.easeOutCubic,
      routerConfig: router,
      builder: (context, child) {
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
        if (authenticationBootstrap.isLoading ||
            authenticationState.isLoading ||
            (signedIn && completingSignIn)) {
          // Only block the full UI while bootstrapping when there is a
          // signed-in user to restore. A fresh install should reach the
          // login page immediately without needing the backend.
          if (signedIn || completingSignIn) {
            return AppStartupView(recoveryAction: switchAccount);
          }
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
        if (signedIn && (passwordChange.isLoading || passwordChange.hasError)) {
          final connectionCheck = Scaffold(
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (passwordChange.hasError)
                        FitErrorState(
                          title: 'We couldn’t connect.',
                          message:
                              'Please check your connection and try again.',
                          onRetry: () => ref.invalidate(
                            staffPasswordChangeRequiredProvider,
                          ),
                        )
                      else
                        const FitLoadingState(label: 'Checking your account…'),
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
          content = child ?? const SizedBox.shrink();
        }
        return PasswordResetSessionObserver(
          child: HostedSessionObserver(child: content),
        );
      },
    );
  }
}

/// Handles a support chat escalation notification tap.
///
/// Verifies the authenticated user is the intended dietitian, then navigates
/// to the existing DietitianConversationPage for the conversation.
void _handleEscalationNotification(
  BuildContext context,
  WidgetRef ref,
  Map<String, dynamic> data,
) {
  final conversationId = data['conversationId'] as String?;
  final escalationId = data['escalationId'] as String?;
  final type = data['type'] as String?;

  // Only handle support chat escalation notifications with valid data.
  if (conversationId == null || conversationId.isEmpty) return;
  if (type != 'support_chat_escalation') return;

  final session = ref.read(routeSessionProvider);
  final user = session.value;

  // Only the assigned dietitian may open the conversation from a notification.
  if (user == null || user.role != FitNepRole.dietitian) return;

  // Navigate to the existing conversation. The route access gate verifies
  // authorization server-side; the conversation page loads the existing
  // conversation document without creating a new one.
  GoRouter.of(context).pushNamed(
    AppRoutes.dietitianClientChatName,
    pathParameters: {'clientId': conversationId},
    extra: escalationId,
  );
}

/// Processes the initial notification when the app is opened from a
/// terminated state (cold start).
///
/// Best-effort: if there is no initial message or processing fails, the app
/// continues normally. The notification record remains visible in the
/// notifications UI for later polling.
Future<void> _processInitialNotification(
  BuildContext context,
  WidgetRef ref,
) async {
  try {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    if (message != null) {
      _handleEscalationNotification(context, ref, message.data);
    }
  } catch (_) {
    // Cold start notification handling is best-effort.
  }
}
