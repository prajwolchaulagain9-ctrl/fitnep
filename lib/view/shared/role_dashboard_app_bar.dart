import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../viewmodel/account/own_profile_controller.dart';
import '../../viewmodel/notifications/notification_controller.dart';
import '../../widgets/fitnep_wordmark.dart';
import '../account/widgets/profile_avatar_button.dart';

/// The top bar of a staff, dietitian or admin Home: the FitNep wordmark and
/// the dashboard title, then the notifications bell (with the unread count)
/// and the initials avatar that opens Profile. It matches the client Home
/// bar, which keeps its own widget.
///
/// There is no side menu or sign-out icon here: Appearance and sign-out (with
/// its confirmation) are in Profile.
class RoleDashboardAppBar extends ConsumerWidget
    implements PreferredSizeWidget {
  const RoleDashboardAppBar({
    required this.title,
    required this.keyPrefix,
    required this.onNotifications,
    required this.onProfile,
    super.key,
  });

  /// The dashboard title, for example "Dietitian dashboard".
  final String title;

  /// Prefix of the bell, badge and avatar keys, for example "dietitian_home".
  final String keyPrefix;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;

  static ValueKey<String> notificationsKey(String prefix) =>
      ValueKey('${prefix}_notifications');
  static ValueKey<String> notificationsBadgeKey(String prefix) =>
      ValueKey('${prefix}_notifications_badge');
  static ValueKey<String> profileKey(String prefix) =>
      ValueKey('${prefix}_profile');

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    return AppBar(
      titleSpacing: 16,
      automaticallyImplyLeading: false,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const FitNepWordmark(width: 32),
          const SizedBox(width: 9),
          Flexible(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      actions: [
        // The tooltip carries the unread count, so screen readers and
        // long-press both announce it.
        IconButton(
          key: notificationsKey(keyPrefix),
          tooltip: unreadCount > 0
              ? 'Notifications, $unreadCount unread'
              : 'Notifications',
          onPressed: onNotifications,
          icon: unreadCount > 0
              ? Badge.count(
                  key: notificationsBadgeKey(keyPrefix),
                  count: unreadCount,
                  maxCount: 99,
                  backgroundColor: colors.primary,
                  textColor: colors.onPrimary,
                  child: const Icon(Icons.notifications_none_rounded),
                )
              : const Icon(Icons.notifications_none_rounded),
        ),
        ProfileAvatarButton(
          key: profileKey(keyPrefix),
          name: ownDisplayName(ref),
          onPressed: onProfile,
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}
