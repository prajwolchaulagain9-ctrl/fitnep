import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/notifications/models/notification_entity.dart';

class EmptyNotifications extends NotificationController {
  @override
  Future<List<NotificationEntity>> build() async => const [];
}
