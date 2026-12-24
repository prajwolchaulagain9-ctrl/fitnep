import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// The dashboard initials button opens the signed-in user's profile.
class ProfileAvatarButton extends StatelessWidget {
  const ProfileAvatarButton({
    required this.name,
    required this.onPressed,
    super.key,
  });

  final String? name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Profile',
    onPressed: onPressed,
    icon: FitAvatar(name: name ?? '', size: AppSizes.avatarSmall),
  );
}
