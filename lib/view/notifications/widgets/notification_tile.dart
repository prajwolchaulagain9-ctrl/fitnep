import 'package:flutter/material.dart';

import '../../../model/notifications/notification_entity.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// One notification in the list. An unread one has a tinted card, a bolder
/// title and an "Unread" chip, so the state never depends on colour alone.
class NotificationTile extends StatelessWidget {
  const NotificationTile({super.key, required this.notification, this.onTap});

  final NotificationEntity notification;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isUnread = !notification.isRead;
    return Semantics(
      container: true,
      button: onTap != null,
      label:
          '${isUnread ? 'Unread' : 'Read'} notification. '
          '${notification.title}. ${notification.message}',
      child: FitCard(
        onTap: onTap,
        color: isUnread
            ? Color.alphaBlend(
                colors.primary.withValues(alpha: 0.06),
                theme.cardTheme.color ?? colors.surface,
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            IconBadge(icon: _icon, tone: _tone),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xs,
                children: [
                  Text(
                    notification.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: isUnread ? FontWeight.w700 : null,
                    ),
                  ),
                  Text(
                    notification.message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Row(
                    spacing: AppSpacing.sm,
                    children: [
                      Expanded(
                        child: Text(
                          formatDateTime(notification.createdAt.toLocal()),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      if (isUnread) const StatusChip(label: 'Unread'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData get _icon => switch (notification.type) {
    NotificationType.dietPlan ||
    NotificationType.mealReminder => Icons.restaurant_menu_rounded,
    NotificationType.weightReminder => Icons.monitor_weight_outlined,
    NotificationType.message => Icons.chat_bubble_outline_rounded,
    NotificationType.supportChatEscalation => Icons.medical_services_outlined,
    NotificationType.mealPhotoFeedback => Icons.photo_outlined,
    NotificationType.task => Icons.task_alt_rounded,
    NotificationType.payment => Icons.payments_outlined,
    NotificationType.assignment => Icons.person_pin_outlined,
    NotificationType.consultation => Icons.event_available_rounded,
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.other => Icons.notifications_none_rounded,
  };

  FitTone get _tone => switch (notification.type) {
    NotificationType.dietPlan ||
    NotificationType.mealReminder => FitTone.success,
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.message ||
    NotificationType.consultation => FitTone.info,
    NotificationType.payment => FitTone.warning,
    NotificationType.task ||
    NotificationType.assignment ||
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.weightReminder ||
    NotificationType.other => FitTone.brand,
  };
}
