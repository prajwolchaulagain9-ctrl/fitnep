import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../viewmodel/authentication/authentication_controller.dart';
import '../../widgets/ui/fitnep_ui.dart';
import '../routes/app_routes.dart';

/// Asks before signing out, then signs out with the existing controller
/// (which ends the server session, falling back to cleanup at the next start
/// when the phone is offline) and opens the login page.
///
/// Returns true only when the user confirmed and sign-out succeeded. A
/// failure is reported by the controller's `errorMessage` and also shown in
/// a snack bar here.
Future<bool> confirmAndSignOut(
  BuildContext context,
  WidgetRef ref, {
  GoRouter? router,
}) async {
  if (ref.read(authenticationControllerProvider).isLoading) return false;
  final navigation = router ?? GoRouter.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final confirmed = await confirmAction(
    context,
    dialogKey: const Key('sign_out_dialog'),
    cancelKey: const Key('sign_out_cancel'),
    confirmKey: const Key('sign_out_confirm'),
    title: 'Sign out?',
    message: 'You will need to sign in again to use FitNep on this device.',
    confirmLabel: 'Sign out',
  );
  if (!confirmed) return false;
  final signedOut = await ref
      .read(authenticationControllerProvider.notifier)
      .signOut();
  if (signedOut) {
    navigation.go(AppRoutes.loginPath);
  } else {
    final message =
        ref.read(authenticationControllerProvider).errorMessage ??
        'We couldn’t sign you out. Please try again.';
    messenger?.showMessage(message, tone: FitTone.danger);
  }
  return signedOut;
}
