import 'package:flutter/material.dart';

import 'account_header.dart';

/// A round initials avatar that opens the account hub. FitNEP stores no
/// profile photos, so it always shows initials (or "?" without a name).
class ProfileAvatarButton extends StatelessWidget {
  const ProfileAvatarButton({
    required this.name,
    required this.onPressed,
    super.key,
  });

  /// The account's full name, or null while it is loading.
  final String? name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return IconButton(
      tooltip: 'Profile',
      onPressed: onPressed,
      icon: CircleAvatar(
        radius: 16,
        backgroundColor: colors.primaryContainer,
        child: Text(
          accountInitials(name ?? ''),
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
          textScaler: TextScaler.noScaling,
        ),
      ),
    );
  }
}
