import '../../model/notifications/notification_destination_record.dart';
import '../../model/notifications/notification_entity.dart';

abstract class NotificationDestinationRepository {
  Future<NotificationDestinationRecord> getRecord(
    NotificationType type,
    String referenceId,
  );
}
