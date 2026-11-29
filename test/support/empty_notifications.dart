import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';

class EmptyNotifications extends NotificationController {
  @override
  Future<List<NotificationEntity>> build() async => const [];
}
