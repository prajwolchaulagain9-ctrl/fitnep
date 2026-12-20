import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../confirm_sign_out.dart';

class DashboardSignOutButton extends ConsumerWidget {
  const DashboardSignOutButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final signingOut = ref.watch(
      authenticationControllerProvider.select((state) => state.isLoading),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: IconButton.outlined(
        tooltip: 'Sign out',
        icon: const Icon(Icons.logout_rounded),
        iconSize: AppSizes.icon,
        style: IconButton.styleFrom(
          foregroundColor: colors.primary,
          backgroundColor: colors.surfaceContainerLow,
          side: BorderSide(color: colors.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.field),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        onPressed: signingOut ? null : () => confirmAndSignOut(context, ref),
      ),
    );
  }
}
