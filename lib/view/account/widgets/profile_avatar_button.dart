import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../authentication/confirm_sign_out.dart';
import 'account_header.dart';

/// The round initials avatar at the top right of every Home. Tapping it
/// opens the account menu (Profile and Sign out) anchored below it; tapping
/// it again, choosing an item or tapping anywhere else closes the menu.
/// FitNEP stores no profile photos, so it always shows initials (or "?"
/// without a name).
///
/// The menu lives in an overlay owned by a [MenuController] kept in this
/// widget's state, so rebuilds of the app bar (for example a new unread
/// count) neither close nor reopen it. Sign out goes through
/// [confirmAndSignOut].
class ProfileAvatarButton extends ConsumerStatefulWidget {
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
  static const signOutItemKey = Key('account_menu_sign_out');

  @override
  ConsumerState<ProfileAvatarButton> createState() =>
      _ProfileAvatarButtonState();
}

class _ProfileAvatarButtonState extends ConsumerState<ProfileAvatarButton> {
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
    final colors = theme.colorScheme;
    final name = widget.name?.trim() ?? '';
    final signingOut = ref.watch(
      authenticationControllerProvider.select((state) => state.isLoading),
    );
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
        MenuItemButton(
          key: ProfileAvatarButton.signOutItemKey,
          leadingIcon: const Icon(Icons.logout_rounded),
          onPressed: signingOut ? null : () => confirmAndSignOut(context, ref),
          child: const Text('Sign out'),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: 'Profile',
        onPressed: _toggle,
        icon: CircleAvatar(
          radius: 16,
          backgroundColor: colors.primaryContainer,
          child: Text(
            accountInitials(name),
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
            textScaler: TextScaler.noScaling,
          ),
        ),
      ),
    );
  }
}
