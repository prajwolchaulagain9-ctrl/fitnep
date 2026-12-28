import 'package:flutter/material.dart';

import '../../../constants/app_assets.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/motion_press.dart';
import 'auth_submit_button.dart';

class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.isLoading = false,
  });

  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    const idle = 'Continue with Google';
    const loading = 'Connecting to Google…';
    final duration = AppMotion.duration(context, AppMotion.fast);
    final logo = Image.asset(
      AppAssets.googleLogo,
      key: const ValueKey('google-logo'),
      width: 20,
      height: 20,
      excludeFromSemantics: true,
    );
    return MotionPress(
      enabled: onPressed != null,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(double.infinity, AppSizes.button),
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        icon: SizedBox.square(
          dimension: 20,
          child: Center(
            child: duration == Duration.zero
                ? logo
                : AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: AppMotion.easeOut,
                    child: isLoading ? const FitSpinner() : logo,
                  ),
          ),
        ),
        label: AuthButtonLabel(
          current: isLoading ? loading : idle,
          alternate: isLoading ? idle : loading,
        ),
      ),
    );
  }
}

class AuthenticationDivider extends StatelessWidget {
  const AuthenticationDivider({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        const Expanded(child: Divider()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'or',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const Expanded(child: Divider()),
      ],
    ),
  );
}
