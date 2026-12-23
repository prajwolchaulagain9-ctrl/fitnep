import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// The round initials avatar at the top right of every Home. Tapping it
/// opens the account menu (the name and Profile) anchored below it; tapping
/// it again, choosing Profile or tapping anywhere else closes the menu.
/// Signing out has its own button beside the avatar.
/// FitNEP stores no profile photos, so it always shows initials (or "?"
/// without a name).
///
/// The menu lives in an overlay owned by a [MenuController] kept in this
/// widget's state, so rebuilds of the app bar (for example a new unread
/// count) neither close nor reopen it.
class ProfileAvatarButton extends StatefulWidget {
  const ProfileAvatarButton({
    required this.name,
    required this.onPressed,
    super.key,
  });

  /// The account's full name, or null while it is loading.
  final String? name;

  /// Opens Profile.
  final VoidCallback onPressed;

  static const menuKey = Key('account_menu');
  static const profileItemKey = Key('account_menu_profile');

  @override
  State<ProfileAvatarButton> createState() => _ProfileAvatarButtonState();
}

class _ProfileAvatarButtonState extends State<ProfileAvatarButton> {
  final _menu = MenuController();

  void _toggle() {
    if (_menu.isOpen) {
      _menu.close();
    } else {
      _menu.open();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.name?.trim() ?? '';
    return MenuAnchor(
      key: ProfileAvatarButton.menuKey,
      controller: _menu,
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        if (name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        MenuItemButton(
          key: ProfileAvatarButton.profileItemKey,
          leadingIcon: const Icon(Icons.person_outline_rounded),
          onPressed: widget.onPressed,
          child: const Text('Profile'),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: 'Profile',
        onPressed: _toggle,
        icon: FitAvatar(name: name, size: AppSizes.avatarSmall),
      ),
    );
  }
}
