import '../models/notification_destination_record.dart';
import '../models/notification_entity.dart';

abstract class NotificationDestinationRepository {
  Future<NotificationDestinationRecord> getRecord(
    NotificationType type,
    String referenceId,
  );
}
