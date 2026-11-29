import '../../model/notifications/notification_entity.dart';

abstract class NotificationRepository {
  Future<List<NotificationEntity>> getNotifications();

  Future<void> markAsRead(String notificationId);

  Future<void> markAllAsRead();
}
