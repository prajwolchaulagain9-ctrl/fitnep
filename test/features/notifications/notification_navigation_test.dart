import 'package:fitnep/features/notifications/data/notification_entity.dart';
import 'package:fitnep/features/notifications/notification_navigation.dart';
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
  test('opens a consultation notification with its own reference id', () {
    final target = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.consultation),
      isClient: true,
    );

    expect(target.routeName, 'consultation-details');
    expect(target.referenceId, 'consultation-1');
    expect(target.hasPathId, isTrue);
  });

  test('rejects a consultation notification without a reference id', () {
    expect(
      () => NotificationNavigationTarget.fromNotification(
        _notification(type: NotificationType.consultation, referenceId: ' '),
      ),
      throwsA(isA<NotificationNavigationException>()),
    );
  });

  test('keeps existing destinations for unrelated notification types', () {
    final plan = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.dietPlan, referenceId: 'plan-1'),
    );
    final message = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.message, referenceId: 'thread-1'),
    );
    final payment = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.payment, referenceId: 'payment-1'),
    );

    expect(plan.routeName, 'diet-plan-details');
    expect(message.routeName, 'message-thread');
    expect(payment.routeName, 'payment-details');
  });

  test('still rejects unsupported notification types', () {
    expect(
      () => NotificationNavigationTarget.fromNotification(
        _notification(type: NotificationType.other, referenceId: 'record-1'),
      ),
      throwsA(isA<NotificationNavigationException>()),
    );
  });
}
