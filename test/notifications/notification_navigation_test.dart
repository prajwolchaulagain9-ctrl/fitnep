import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/notifications/providers/notification_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

NotificationEntity _notification({
  required NotificationType type,
  String? referenceId = 'consultation-1',
}) => NotificationEntity(
  id: 'notification-1',
  recipientId: 'client-1',
  title: 'Consultation scheduled',
  message: 'Your care team scheduled a consultation.',
  type: type,
  referenceId: referenceId,
  isRead: false,
  createdAt: DateTime.utc(2026, 12, 1),
);

void main() {
  // A consultation notice carries the consultation's ID, not a plan's or a
  // client's, so it must open that record.
  test("Given a consultation notification with its own reference id, when it opens, then it opens the consultation", () {
    final target = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.consultation),
      isClient: true,
    );

    expect(target.routeName, 'consultation-details');
    expect(target.referenceId, 'consultation-1');
    expect(target.hasPathId, isTrue);
  });
}
