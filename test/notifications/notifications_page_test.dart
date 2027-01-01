import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/notifications/data/notification_repository.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/notifications/screens/notifications_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  // Only the notice that was opened may count as read; the other one must stay
  // unread.
  testWidgets(
    "Given customer history, when the user opens Meals and Weight Tracking, then each opens and is marked read",
    (tester) async {
      final repository = _FakeNotificationRepository([
        _notification(
          title: 'Upcoming meal: Lunch',
          isRead: false,
          createdAt: DateTime.utc(2026, 12, 10, 6),
          type: NotificationType.mealReminder,
          referenceId: '2026-12-10',
        ),
        _notification(
          title: 'Weight Update Reminder',
          isRead: false,
          createdAt: DateTime.utc(2026, 12, 10, 8),
          type: NotificationType.weightReminder,
          referenceId: '1796868900000',
        ),
      ]);
      final router = _buildTestRouter(isCustomer: true);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final meal = find.text('Upcoming meal: Lunch');
      final weight = find.text('Weight Update Reminder');
      expect(find.text('Notifications'), findsOneWidget);
      expect(
        tester.getTopLeft(weight).dy,
        lessThan(tester.getTopLeft(meal).dy),
      );
      await tester.tap(meal);
      await tester.pumpAndSettle();
      expect(find.text('Meals screen'), findsOneWidget);
      expect(repository.markedIds, ['Upcoming meal: Lunch']);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('1 unread'), findsOneWidget);
      await tester.tap(weight);
      await tester.pumpAndSettle();
      expect(find.text('BMI and weight screen'), findsOneWidget);
      expect(repository.markedIds, [
        'Upcoming meal: Lunch',
        'Weight Update Reminder',
      ]);
    },
  );
}

class _FakeNotificationRepository implements NotificationRepository {
  List<NotificationEntity> notifications;
  final List<String> markedIds = [];

  _FakeNotificationRepository(List<NotificationEntity> notifications)
    : notifications = List<NotificationEntity>.of(notifications);

  @override
  Future<List<NotificationEntity>> getNotifications() async => notifications;

  @override
  Future<void> markAsRead(String notificationId) async {
    markedIds.add(notificationId);
  }

  @override
  Future<void> markAllAsRead() async {
    notifications = notifications
        .map(
          (notification) => notification.isRead
              ? notification
              : notification.copyWith(isRead: true),
        )
        .toList(growable: false);
  }
}

NotificationEntity _notification({
  required String title,
  required bool isRead,
  required DateTime createdAt,
  NotificationType type = NotificationType.message,
  String? referenceId,
}) {
  return NotificationEntity(
    id: title,
    recipientId: 'user-1',
    title: title,
    message: 'Notification message',
    type: type,
    referenceId: referenceId,
    isRead: isRead,
    createdAt: createdAt,
  );
}

GoRouter _buildTestRouter({bool isCustomer = false}) {
  Widget destination(String label, GoRouterState state) {
    return Scaffold(body: Text('$label:${state.pathParameters['id']}'));
  }

  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => NotificationsPage(isCustomer: isCustomer),
      ),
      GoRoute(
        path: AppRoutes.clientMeals,
        builder: (_, _) => const Scaffold(body: Text('Meals screen')),
      ),
      GoRoute(
        path: AppRoutes.clientWellness,
        builder: (_, _) => const Scaffold(body: Text('BMI and weight screen')),
      ),
      GoRoute(
        path: AppRoutes.dietPlanDetails,
        name: AppRoutes.dietPlanDetailsName,
        builder: (_, state) => destination('plan', state),
      ),
      GoRoute(
        path: AppRoutes.messageThread,
        name: AppRoutes.messageThreadName,
        builder: (_, state) => destination('message', state),
      ),
      GoRoute(
        path: AppRoutes.taskDetails,
        name: AppRoutes.taskDetailsName,
        builder: (_, state) => destination('task', state),
      ),
      GoRoute(
        path: AppRoutes.paymentDetails,
        name: AppRoutes.paymentDetailsName,
        builder: (_, state) => destination('payment', state),
      ),
    ],
  );
}
