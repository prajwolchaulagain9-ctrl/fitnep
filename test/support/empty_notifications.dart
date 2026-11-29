import 'package:fitnep/features/notifications/view_model/notification_controller.dart';
import 'package:fitnep/features/notifications/model/notification_entity.dart';

class EmptyNotifications extends NotificationController {
  @override
  Future<List<NotificationEntity>> build() async => const [];
}
