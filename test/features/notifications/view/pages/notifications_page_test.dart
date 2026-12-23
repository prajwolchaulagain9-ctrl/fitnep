import 'dart:async';

import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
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

  testWidgets(
    "Given customer history, when the app resumes, then history refreshes",
    (tester) async {
      final repository = _FakeNotificationRepository([]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: NotificationsPage(isCustomer: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No notifications yet'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      repository.notifications.add(
        _notification(
          title: 'Upcoming meal: Lunch',
          isRead: false,
          createdAt: DateTime.utc(2026, 12, 10, 6),
          type: NotificationType.mealReminder,
          referenceId: '2026-12-10',
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Upcoming meal: Lunch'), findsOneWidget);
      expect(find.text('1 unread'), findsOneWidget);
    },
  );

  testWidgets(
    "Given notifications, when the list shows, then newest notifications show first with an accurate unread count",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(
              _FakeNotificationRepository([
                _notification(
                  title: 'Older notification',
                  isRead: false,
                  createdAt: DateTime.utc(2026, 11, 17, 9),
                ),
                _notification(
                  title: 'Newest notification',
                  isRead: true,
                  createdAt: DateTime.utc(2026, 11, 18, 9),
                ),
                _notification(
                  title: 'Unread notification',
                  isRead: false,
                  createdAt: DateTime.utc(2026, 11, 16, 9),
                ),
              ]),
            ),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('2 unread'), findsOneWidget);
      expect(find.text('Unread'), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('Newest notification')).dy,
        lessThan(tester.getTopLeft(find.text('Older notification')).dy),
      );
    },
  );

  testWidgets(
    "Given the API returns no notifications, when the list shows, then the empty state shows",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(
              _FakeNotificationRepository(const []),
            ),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('0 unread'), findsOneWidget);
      expect(find.text('No notifications yet'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a compact mobile screen, when notification content shows, then it fits the screen",
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(
              _FakeNotificationRepository([
                NotificationEntity(
                  id: 'compact-screen',
                  recipientId: 'user-1',
                  title: 'Your weekly nutrition plan has been updated',
                  message: 'Review the latest meal guidance prepared by your dietitian.',
                  type: NotificationType.dietPlan,
                  referenceId: 'plan-1',
                  isRead: false,
                  createdAt: DateTime.utc(2026, 11, 18, 9),
                ),
              ]),
            ),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('1 unread'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given notifications load and then fail, when the page shows, then loading and error states show",
    (tester) async {
      final pendingNotifications = Completer<List<NotificationEntity>>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(
              _FutureNotificationRepository(pendingNotifications.future),
            ),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );
      await tester.pump();

      expect(find.text('Loading notifications...'), findsOneWidget);

      pendingNotifications.completeError(Exception('Server unavailable'));
      await tester.pumpAndSettle();

      expect(find.text('Could not load notifications'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    },
  );

  final navigationCases = <(NotificationType, String, String)>[
    (NotificationType.dietPlan, 'plan-42', 'plan:plan-42'),
    (NotificationType.message, 'conversation-42', 'message:conversation-42'),
    (NotificationType.task, 'task-42', 'task:task-42'),
    (NotificationType.payment, 'payment-42', 'payment:payment-42'),
  ];

  for (final testCase in navigationCases) {
    testWidgets(
      "Given a notification for ${testCase.$1.name}, when it opens, then the correct destination opens",
      (tester) async {
        final repository = _FakeNotificationRepository([
          _notification(
            title: 'Open ${testCase.$1.name}',
            isRead: false,
            createdAt: DateTime.utc(2026, 11, 18, 9),
            type: testCase.$1,
            referenceId: testCase.$2,
          ),
        ]);
        final router = _buildTestRouter();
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

        await tester.tap(find.text('Open ${testCase.$1.name}'));
        await tester.pumpAndSettle();

        expect(find.text(testCase.$3), findsOneWidget);
        expect(repository.markedIds, ['Open ${testCase.$1.name}']);
      },
    );
  }

  testWidgets(
    "Given an invalid reference, when a notification is opened, then the page does not navigate or mark it read",
    (tester) async {
      final repository = _FakeNotificationRepository([
        _notification(
          title: 'Invalid reference notification',
          isRead: false,
          createdAt: DateTime.utc(2026, 11, 18, 9),
          type: NotificationType.task,
          referenceId: '   ',
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Invalid reference notification'));
      await tester.pump();

      expect(
        find.text(
          'This notification has an invalid reference and cannot be opened.',
        ),
        findsOneWidget,
      );
      expect(repository.markedIds, isEmpty);
    },
  );

  testWidgets(
    "Given unread notifications, when mark-all runs, then all unread notifications are marked and success feedback shows",
    (tester) async {
      final markAllCompleter = Completer<void>();
      final repository = _FakeNotificationRepository([
        _notification(
          title: 'Unread notification',
          isRead: false,
          createdAt: DateTime.utc(2026, 11, 18, 9),
        ),
        _notification(
          title: 'Already read notification',
          isRead: true,
          createdAt: DateTime.utc(2026, 11, 17, 9),
        ),
      ], markAllCompleter: markAllCompleter);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mark all as read'));
      await tester.pump();

      expect(find.text('Marking as read...'), findsOneWidget);
      expect(repository.markAllCalls, 1);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Marking as read...'),
            )
            .onPressed,
        isNull,
      );

      markAllCompleter.complete();
      await tester.pumpAndSettle();

      expect(find.text('0 unread'), findsOneWidget);
      expect(find.text('Unread'), findsNothing);
      expect(find.text('Mark all as read'), findsNothing);
      expect(find.text('All notifications marked as read.'), findsOneWidget);
    },
  );

  testWidgets(
    "Given every notification is already read, when the list shows, then mark-all is hidden",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(
              _FakeNotificationRepository([
                _notification(
                  title: 'Read notification',
                  isRead: true,
                  createdAt: DateTime.utc(2026, 11, 18, 9),
                ),
              ]),
            ),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('0 unread'), findsOneWidget);
      expect(find.text('Mark all as read'), findsNothing);
    },
  );

  testWidgets(
    "Given mark-all fails, when the failure returns, then unread UI stays and retry is allowed",
    (tester) async {
      final repository = _FakeNotificationRepository([
        _notification(
          title: 'Unread notification',
          isRead: false,
          createdAt: DateTime.utc(2026, 11, 18, 9),
        ),
      ], markAllError: Exception('Network unavailable'));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(home: NotificationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mark all as read'));
      await tester.pumpAndSettle();

      expect(find.text('1 unread'), findsOneWidget);
      expect(find.text('Unread'), findsOneWidget);
      expect(find.text('Mark all as read'), findsOneWidget);
      expect(
        find.text(
          'FitNep could not mark notifications as read. Please try again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Exception'), findsNothing);
      expect(repository.markAllCalls, 1);
    },
  );
}

class _FakeNotificationRepository implements NotificationRepository {
  List<NotificationEntity> notifications;
  final Completer<void>? markAllCompleter;
  final Object? markAllError;
  final List<String> markedIds = [];
  int markAllCalls = 0;

  _FakeNotificationRepository(
    List<NotificationEntity> notifications, {
    this.markAllCompleter,
    this.markAllError,
  }) : notifications = List<NotificationEntity>.of(notifications);

  @override
  Future<List<NotificationEntity>> getNotifications() async => notifications;

  @override
  Future<void> markAsRead(String notificationId) async {
    markedIds.add(notificationId);
  }

  @override
  Future<void> markAllAsRead() async {
    markAllCalls++;
    if (markAllError != null) throw markAllError!;
    if (markAllCompleter != null) await markAllCompleter!.future;
    notifications = notifications
        .map(
          (notification) => notification.isRead
              ? notification
              : notification.copyWith(isRead: true),
        )
        .toList(growable: false);
  }
}

class _FutureNotificationRepository implements NotificationRepository {
  final Future<List<NotificationEntity>> notifications;

  _FutureNotificationRepository(this.notifications);

  @override
  Future<List<NotificationEntity>> getNotifications() => notifications;

  @override
  Future<void> markAsRead(String notificationId) async {}

  @override
  Future<void> markAllAsRead() async {}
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
