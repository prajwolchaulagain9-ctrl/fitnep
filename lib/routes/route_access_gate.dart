import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/app_config.dart';
import '../account/models/role_permissions.dart';
import '../account/providers/authorization_refresh.dart';
import '../shared/data/authorization_repository.dart';
import '../account/models/account.dart';
import '../account/providers/account_session.dart';
import '../authentication/providers/authentication_controller.dart';
import '../shared/widgets/ui/fitnep_ui.dart';
import '../shared/widgets/app_startup_view.dart';
import '../authentication/screens/registration_privacy_gate.dart';
import '../authentication/widgets/hosted_session_gate.dart';
import '../onboarding/client_onboarding_status.dart';
import '../onboarding/client_onboarding_providers.dart';
export '../account/models/role_permissions.dart';
export '../account/providers/route_session.dart';
import 'app_routes.dart';
import '../account/providers/route_session.dart';

/// Prevents route builders from exposing protected content to the wrong role.
class RouteAccessGate extends ConsumerWidget {
  const RouteAccessGate({
    required this.requiredPermission,
    required this.builder,
    this.requiresClientOnboarding = false,
    this.allowOfflineMeals = false,
    super.key,
  });

  final String requiredPermission;
  final WidgetBuilder builder;
  final bool requiresClientOnboarding;
  final bool allowOfflineMeals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(routeSessionProvider)
        .when(
          skipLoadingOnRefresh: false,
          skipLoadingOnReload: false,
          loading: () =>
              const AppStartupView(loadingLabel: 'Checking your account…'),
          error: (error, stackTrace) => _AccessMessage(
            title: 'Access unavailable',
            message: error is AuthorizationFailure
                ? error.message
                : 'FitNep could not verify your session. Please try again.',
            onRetry: () {
              ref.invalidate(accountSessionProvider);
              ref.invalidate(routeSessionProvider);
            },
          ),
          data: (session) {
            if (session == null) {
              return const _AccessMessage(
                title: 'Sign in required',
                message: 'Sign in to access this FitNep page.',
              );
            }
            if (!session.authorization.hasPermission(requiredPermission)) {
              return AccessDeniedPage(permission: requiredPermission);
            }
            Widget child = KeyedSubtree(
              key: ValueKey((
                session.uid,
                session.role,
                ref.watch(authorizationEpochProvider),
              )),
              child: requiresClientOnboarding
                  ? _ClientOnboardingGate(uid: session.uid, builder: builder)
                  : Builder(builder: builder),
            );
            if (AppConfig.hostedSessionsEnabled) {
              child = HostedSessionGate(
                uid: session.uid,
                allowOfflineClientSession:
                    allowOfflineMeals && session.role == FitNepRole.client,
                child: child,
              );
            }
            if (!AppConfig.useFirebaseEmulators &&
                session.role == FitNepRole.client) {
              child = RegistrationPrivacyGate(uid: session.uid, child: child);
            }
            return child;
          },
        );
  }
}

class _ClientOnboardingGate extends ConsumerWidget {
  const _ClientOnboardingGate({required this.uid, required this.builder});

  final String uid;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = clientOnboardingStatusProvider(uid);
    return ref
        .watch(progress)
        .when(
          skipLoadingOnRefresh: false,
          loading: () =>
              const AppStartupView(loadingLabel: 'Checking your setup…'),
          error: (_, _) => _AccessMessage(
            title: 'Could not load your setup',
            message: 'Check your connection and try again.',
            onRetry: () => ref.invalidate(progress),
          ),
          data: (status) {
            if (status != ClientOnboardingStatus.pending) {
              return builder(context);
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted &&
                  ref.read(progress).value == ClientOnboardingStatus.pending) {
                context.goNamed(AppRoutes.clientOnboardingName);
              }
            });
            return const AppStartupView(loadingLabel: 'Opening your setup…');
          },
        );
  }
}

class _AccessMessage extends ConsumerWidget {
  const _AccessMessage({
    required this.title,
    required this.message,
    this.onRetry,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: const FitAppBar(title: 'FitNep'),
    body: FitPageBody(
      maxWidth: AppLayout.messageWidth,
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FitErrorState(
                icon: onRetry == null
                    ? Icons.lock_outline_rounded
                    : Icons.error_outline_rounded,
                title: title,
                message: message,
                onRetry: onRetry,
              ),
              OutlinedButton(
                onPressed: () => context.go(AppRoutes.dashboard),
                child: const Text('Back to FitNep'),
              ),
              if (ref.watch(authenticationStateProvider).value != null)
                TextButton(
                  onPressed: () => ref
                      .read(authenticationControllerProvider.notifier)
                      .signOut(),
                  child: const Text('Sign out'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class AccessDeniedPage extends ConsumerStatefulWidget {
  const AccessDeniedPage({required this.permission, super.key});
  final String permission;
  @override
  ConsumerState<AccessDeniedPage> createState() => _AccessDeniedPageState();
}

class _AccessDeniedPageState extends ConsumerState<AccessDeniedPage> {
  @override
  void initState() {
    super.initState();
    // The server checks the attempted permission itself and writes DENIED.
    // Flutter cannot forge an audit result or actor.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await ref
            .read(authorizationRepositoryProvider)
            .checkPermission(widget.permission);
      } catch (_) {
        /* The visible denial remains clear even during an outage. */
      }
    });
  }

  @override
  Widget build(BuildContext context) => const _AccessMessage(
    title: 'Access denied',
    message: 'You do not have permission to access this feature.',
  );
}
