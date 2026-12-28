import 'package:flutter/material.dart';

import '../../../constants/app_assets.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/motion_press.dart';
import '../../theme/app_theme.dart';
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
    final theme = Theme.of(context);
    final progressTheme = AppTheme.preLoginProgressTheme(context);
    final foreground = theme.colorScheme.onSurface;
    final enabled = !isLoading && onPressed != null;
    final logo = Image.asset(
      AppAssets.googleLogo,
      width: 20,
      height: 20,
      excludeFromSemantics: true,
    );
    return MotionPress(
      enabled: enabled,
      child: OutlinedButton(
        onPressed: enabled ? onPressed : null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(double.infinity, AppSizes.button),
          foregroundColor: foreground,
          disabledForegroundColor: isLoading
              ? progressTheme.colorScheme.onSurface
              : null,
          disabledBackgroundColor: isLoading
              ? progressTheme.scaffoldBackgroundColor
              : null,
          animationDuration: isLoading ? Duration.zero : null,
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: AuthButtonLabel(
          label: 'Continue with Google',
          loadingLabel: 'Connecting…',
          loading: isLoading,
          idleIcon: logo,
          spinnerSize: 20,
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
