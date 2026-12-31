import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// The round initials avatar at the top right of every Home. Tapping it opens
/// Profile; signing out has its own button beside it.
///
/// FitNEP stores no profile photos, so it always shows initials (or "?"
/// without a name).
class ProfileAvatarButton extends StatelessWidget {
  const ProfileAvatarButton({
    required this.name,
    required this.onPressed,
    super.key,
  });

  final String? name;

  /// Opens Profile.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Profile',
    onPressed: onPressed,
    icon: FitAvatar(name: name?.trim() ?? '', size: AppSizes.avatarSmall),
  );
}
