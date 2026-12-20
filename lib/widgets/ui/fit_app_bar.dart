import 'package:flutter/material.dart';

import '../../view/shared/top_back_button.dart';

/// The top bar of every page below a role's Home: the page title, the page's
/// own actions and the back control, always last at the top right (see
/// [TopBackButton]). The back control shows only when there is a page to go
/// back to, so tab pages use this bar too.
///
/// A form that is closed instead of left uses [FitAppBar.form].
class FitAppBar extends StatelessWidget implements PreferredSizeWidget {
  const FitAppBar({
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.showBack = true,
    super.key,
  }) : _isForm = false,
       onClose = null;

  /// A form opened on top of another page: a Close button at the top left
  /// and no back control. Pass null for [onClose] while the form is saving.
  const FitAppBar.form({
    required this.title,
    required this.onClose,
    this.actions = const [],
    super.key,
  }) : _isForm = true,
       showBack = false,
       subtitle = null;

  final String title;

  /// A short line under the title, such as "12 changes recorded".
  final String? subtitle;

  /// The page's own actions, before the back control. Every `IconButton`
  /// needs a tooltip.
  final List<Widget> actions;

  /// False only for a page the user must not leave, such as a required
  /// check.
  final bool showBack;

  final VoidCallback? onClose;
  final bool _isForm;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final subtitle = this.subtitle;
    return AppBar(
      automaticallyImplyLeading: false,
      leading: _isForm
          ? IconButton(
              tooltip: 'Close',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded),
            )
          : null,
      title: subtitle == null
          ? Text(title)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
      actions: [...actions, if (showBack) const TopBackButton()],
    );
  }
}
