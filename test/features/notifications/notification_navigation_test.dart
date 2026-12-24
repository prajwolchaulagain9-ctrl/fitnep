import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/viewmodel/notifications/notification_navigation.dart';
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
  test("Given a consultation notification with its own reference id, when it opens, then it opens the consultation", () {
    final target = NotificationNavigationTarget.fromNotification(
      _notification(type: NotificationType.consultation),
      isClient: true,
    );

    expect(target.routeName, 'consultation-details');
    expect(target.referenceId, 'consultation-1');
    expect(target.hasPathId, isTrue);
  });

  test("Given a consultation notification without a reference id, when it opens, then it is rejected", () {
    expect(
      () => NotificationNavigationTarget.fromNotification(
        _notification(type: NotificationType.consultation, referenceId: ' '),
      ),
      throwsA(isA<NotificationNavigationException>()),
    );
  });

  test("Given an unrelated notification type, when it opens, then it keeps its existing destination", () {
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

  test('routes an escalation alert to the same chat for both roles', () {
    final alert = _notification(
      type: NotificationType.supportChatEscalation,
      referenceId: 'client-1',
    );
    expect(
      NotificationNavigationTarget.fromNotification(
        alert,
        isClient: true,
      ).location,
      '/client/support-chat',
    );
    expect(
      NotificationNavigationTarget.fromNotification(alert).location,
      '/dietitian/chat/client-1',
    );
  });

  test('opens the original reviewed photo in the client account', () {
    final alert = _notification(
      type: NotificationType.mealPhotoFeedback,
      referenceId: 'reviewed-photo',
    );
    expect(
      NotificationNavigationTarget.fromNotification(
        alert,
        isClient: true,
      ).location,
      '/client/meals/photos/reviewed-photo',
    );
    expect(
      () => NotificationNavigationTarget.fromNotification(alert),
      throwsA(isA<NotificationNavigationException>()),
    );
  });

  test("Given an unsupported notification type, when it opens, then it is still rejected", () {
    expect(
      () => NotificationNavigationTarget.fromNotification(
        _notification(type: NotificationType.other, referenceId: 'record-1'),
      ),
      throwsA(isA<NotificationNavigationException>()),
    );
  });
}
