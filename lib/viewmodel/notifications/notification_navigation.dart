import '../../view/routes/app_routes.dart';
import '../../model/notifications/notification_entity.dart';

class NotificationNavigationTarget {
  final String? routeName;
  final String? location;
  final String referenceId;
  final bool hasPathId;

  const NotificationNavigationTarget({
    required String this.routeName,
    required this.referenceId,
    this.hasPathId = true,
  }) : location = null;

  const NotificationNavigationTarget._location(
    String this.location,
    this.referenceId,
  ) : routeName = null,
      hasPathId = false;

  factory NotificationNavigationTarget.fromNotification(
    NotificationEntity notification, {
    bool isClient = false,
  }) {
    final referenceId = notification.referenceId?.trim();
    if (referenceId == null || referenceId.isEmpty) {
      throw const NotificationNavigationException(
        'This notification has an invalid reference and cannot be opened.',
      );
    }

    if (notification.type == NotificationType.supportChatEscalation) {
      final location = isClient
          ? AppRoutes.clientSupportChat
          : AppRoutes.dietitianClientChat(referenceId);
      return NotificationNavigationTarget._location(location, referenceId);
    }

    if (isClient) {
      final location = switch (notification.type) {
        NotificationType.mealReminder => AppRoutes.clientMeals,
        NotificationType.weightReminder => AppRoutes.clientWellness,
        NotificationType.mealPhotoFeedback => AppRoutes.clientMealPhotoPreview(
          referenceId,
        ),
        _ => null,
      };
      if (location != null) {
        return NotificationNavigationTarget._location(location, referenceId);
      }
    }

    final routeName = switch (notification.type) {
      NotificationType.dietPlan => AppRoutes.dietPlanDetailsName,
      NotificationType.message => AppRoutes.messageThreadName,
      NotificationType.task => AppRoutes.taskDetailsName,
      NotificationType.payment => AppRoutes.paymentDetailsName,
      NotificationType.assignment => AppRoutes.dietitianAssignedClientName,
      NotificationType.intake =>
        isClient
            ? AppRoutes.clientIntakeName
            : AppRoutes.dietitianClientIntakeName,
      NotificationType.membership => AppRoutes.clientMembershipName,
      NotificationType.consultation => AppRoutes.consultationDetailsName,
      NotificationType.mealReminder ||
      NotificationType.weightReminder ||
      NotificationType.supportChatEscalation ||
      NotificationType.mealPhotoFeedback ||
      NotificationType.other => throw const NotificationNavigationException(
        'This notification type does not have a destination yet.',
      ),
    };

    return NotificationNavigationTarget(
      routeName: routeName,
      referenceId: referenceId,
      hasPathId:
          notification.type != NotificationType.membership &&
          !(notification.type == NotificationType.intake && isClient),
    );
  }
}

class NotificationNavigationException implements Exception {
  final String message;

  const NotificationNavigationException(this.message);

  @override
  String toString() => message;
}
