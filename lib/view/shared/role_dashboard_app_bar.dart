import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../viewmodel/account/own_profile_controller.dart';
import '../../viewmodel/notifications/notification_controller.dart';
import '../../widgets/fitnep_wordmark.dart';
import '../account/widgets/profile_avatar_button.dart';
import '../authentication/widgets/dashboard_sign_out_button.dart';

/// The top bar of every role's Home: the FitNep mark and the dashboard name,
/// then notifications (with the unread count), the profile avatar and sign
/// out, always in this order.
class RoleDashboardAppBar extends ConsumerWidget
    implements PreferredSizeWidget {
  const RoleDashboardAppBar({
    required this.title,
    required this.keyPrefix,
    required this.onNotifications,
    required this.onProfile,
    this.displayName,
    super.key,
  });

  /// The dashboard title, for example "Dietitian dashboard".
  final String title;

  /// Prefix of the dashboard action keys, for example "dietitian_home".
  final String keyPrefix;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;

  /// The name behind the avatar initials, when the page already has it. By
  /// default it comes from the account's own profile.
  final ValueGetter<String?>? displayName;

  static ValueKey<String> notificationsKey(String prefix) =>
      ValueKey('${prefix}_notifications');
  static ValueKey<String> notificationsBadgeKey(String prefix) =>
      ValueKey('${prefix}_notifications_badge');
  static ValueKey<String> profileKey(String prefix) =>
      ValueKey('${prefix}_profile');
  static ValueKey<String> signOutKey(String prefix) =>
      ValueKey('${prefix}_sign_out');

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    const bell = Icon(Icons.notifications_none_rounded);
    final displayName = this.displayName;
    return AppBar(
      automaticallyImplyLeading: false,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          const FitNepWordmark(width: 32),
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
                  child: bell,
                )
              : bell,
        ),
        ProfileAvatarButton(
          key: profileKey(keyPrefix),
          name: displayName == null ? ownDisplayName(ref) : displayName(),
          onPressed: onProfile,
        ),
        DashboardSignOutButton(key: signOutKey(keyPrefix)),
      ],
    );
  }
}
