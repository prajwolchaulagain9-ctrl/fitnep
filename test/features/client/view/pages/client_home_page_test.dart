import 'package:fitnep/features/onboarding/model/client_onboarding_status.dart';
import 'package:fitnep/features/onboarding/view_model/client_onboarding_providers.dart';

import '../../../../support/offline_hosted_session.dart';

import 'package:fitnep/app/routes/app_router.dart';
import 'package:fitnep/app/routes/app_routes.dart';
import 'package:fitnep/app/routes/route_access_gate.dart';
import 'package:fitnep/app/theme/app_theme.dart';
import 'package:fitnep/features/authentication/model/registration_privacy.dart';
import 'package:fitnep/features/client/view/pages/client_home_page.dart';
import 'package:fitnep/features/health_assessment/model/client_intake_remote_datasource.dart';
import 'package:fitnep/features/health_assessment/model/intake_workspace_repository.dart';
import 'package:fitnep/features/health_assessment/model/client_intake.dart';
import 'package:fitnep/features/health_assessment/model/client_intake_form.dart';
import 'package:fitnep/features/health_assessment/view_model/client_intake_controller.dart';
import 'package:fitnep/features/notifications/model/notification_entity.dart';
import 'package:fitnep/features/notifications/model/notification_repository.dart';
import 'package:fitnep/features/notifications/view_model/notification_controller.dart';
import 'package:fitnep/features/notifications/view/pages/notifications_page.dart';
import 'package:fitnep/features/packages/model/package_purchase_entity.dart';
import 'package:fitnep/features/packages/model/package_purchase_repository.dart';
import 'package:fitnep/features/packages/view_model/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'the dashboard hides the intake card after a successful submission',
    (tester) async {
      final theme = AppTheme.dark;
      final workspace = _DraftIntake();
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
            ),
          ),
          registrationAcceptedProvider.overrideWith((ref, uid) async => true),
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'authenticated-client',
              role: FitNepRole.client,
              auditRead: false,
              paymentsVerify: false,
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(
            _FakeNotificationRepository([]),
          ),
          packagePurchaseRepositoryProvider.overrideWithValue(
            _EmptyPurchases(),
          ),
          intakeWorkspaceRepositoryProvider.overrideWithValue(workspace),
          ownClientIntakeProvider('authenticated-client')
              .overrideWith((ref) async {
                final latest = workspace.latest;
                if (latest == null) {
                  throw const ClientIntakeException(
                    ClientIntakeFailure.notFound,
                    'Intake unavailable.',
                  );
                }
                return latest;
              }),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router, theme: theme),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue your onboarding'));
      await tester.pumpAndSettle();
      expect(find.text('Step 3 of 3'), findsOneWidget);
      final submit = find.text('Submit intake');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Intake submitted'), findsOneWidget);
      final confirmation = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(
        confirmation.backgroundColor,
        theme.colorScheme.surfaceContainerHigh,
      );
      expect(confirmation.behavior, SnackBarBehavior.floating);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
      expect(find.text('Edit health information'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);
      expect(find.text('Step 3 of 3'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Intake submitted'), findsOneWidget);
      expect(find.text('Review sharing'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Intake submitted'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('Continue your onboarding'), findsNothing);
    },
  );

  testWidgets('client home opens notifications and a pending intake request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeNotificationRepository([
      NotificationEntity(
        id: 'intake-request',
        recipientId: 'authenticated-client',
        title: 'Intake information requested',
        message: 'Open the intake form to review the request.',
        type: NotificationType.intake,
        referenceId: 'authenticated-client',
        isRead: false,
        createdAt: DateTime.utc(2026, 11, 18),
      ),
      _notification('read', isRead: true, day: 17),
      _notification('older-unread', isRead: false, day: 16),
    ]);
    final container = ProviderContainer(
      overrides: [
        offlineHostedSessionOverride,
        clientOnboardingProgressProvider.overrideWith(
          (ref, uid) async => const ClientOnboardingProgress(
            status: ClientOnboardingStatus.completed,
          ),
        ),
        registrationAcceptedProvider.overrideWith((ref, uid) async => true),
        routeSessionProvider.overrideWith(
          (ref) async => (
            uid: 'authenticated-client',
            role: FitNepRole.client,
            auditRead: false,
            paymentsVerify: false,
          ),
        ),
        notificationRepositoryProvider.overrideWithValue(repository),
        ownClientIntakeProvider('authenticated-client').overrideWith(
          (ref) async => const ClientIntake(
            clientId: 'authenticated-client',
            allergies: [],
            medicalConditions: [],
            sections: [],
            submittedAt: null,
            updatedAt: null,
            status: ClientIntakeStatus.informationRequested,
            reviewAction: ClientIntakeReviewAction.clarificationRequested,
            reviewNote: 'Synthetic clarification note',
          ),
        ),
        packagePurchaseRepositoryProvider.overrideWithValue(_EmptyPurchases()),
      ],
    );
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    router.goNamed(AppRoutes.clientHomeName);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('FitNEP'), findsOneWidget);
    expect(find.text('Continue your onboarding'), findsNothing);
    expect(find.byKey(ClientHomePage.notificationButtonKey), findsOneWidget);
    expect(find.byKey(ClientHomePage.notificationBadgeKey), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(ClientHomePage.notificationButtonKey));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsPage), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Intake information requested'), findsOneWidget);
    expect(find.text('Synthetic clarification note'), findsNothing);

    await tester.tap(find.text('Mark All as Read'));
    await tester.pumpAndSettle();

    expect(repository.markAllCalls, 1);
    expect(find.text('0 unread'), findsOneWidget);

    await tester.tap(find.text('Intake information requested'));
    await tester.pumpAndSettle();
    expect(find.text('Your intake form'), findsOneWidget);
    expect(find.text('Pending Information'), findsOneWidget);
    expect(find.text('Synthetic clarification note'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ClientHomePage), findsOneWidget);
    expect(find.byKey(ClientHomePage.notificationBadgeKey), findsNothing);
  });
}

class _DraftIntake extends Fake implements IntakeWorkspaceRepository {
  static const _answers = {
    IntakeField.height: '175',
    IntakeField.weight: '70',
    IntakeField.goals: 'Improve endurance',
    IntakeField.medicalHistory: 'None',
    IntakeField.allergies: 'None',
    IntakeField.restrictions: 'None',
    IntakeField.foodPreferences: 'Rice',
  };
  ClientIntake? latest;

  @override
  Future<IntakeFormWorkspace> load(String uid) async => IntakeFormWorkspace(
    answers: _answers,
    version: latest == null ? 0 : 1,
    draftRevision: latest == null ? 1 : 0,
    profileReady: true,
    latest: latest,
  );

  @override
  Future<IntakeFormWorkspace> submit(
    String uid,
    IntakeFormChange change,
    String requestId,
  ) {
    latest = ClientIntake(
      clientId: uid,
      allergies: [],
      medicalConditions: [],
      sections: [],
      submittedAt: null,
      updatedAt: null,
    );
    return load(uid);
  }
}

class _EmptyPurchases extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}

class _FakeNotificationRepository implements NotificationRepository {
  List<NotificationEntity> notifications;
  int markAllCalls = 0;

  _FakeNotificationRepository(List<NotificationEntity> notifications)
    : notifications = List<NotificationEntity>.of(notifications);

  @override
  Future<List<NotificationEntity>> getNotifications() async =>
      List<NotificationEntity>.unmodifiable(notifications);

  @override
  Future<void> markAsRead(String notificationId) async {
    notifications = notifications
        .map(
          (notification) => notification.id == notificationId
              ? notification.copyWith(isRead: true)
              : notification,
        )
        .toList(growable: false);
  }

  @override
  Future<void> markAllAsRead() async {
    markAllCalls++;
    notifications = notifications
        .map((notification) => notification.copyWith(isRead: true))
        .toList(growable: false);
  }
}

NotificationEntity _notification(
  String id, {
  required bool isRead,
  required int day,
}) {
  return NotificationEntity(
    id: id,
    recipientId: 'authenticated-client',
    title: id
        .split('-')
        .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' '),
    message: 'Notification message',
    type: NotificationType.message,
    referenceId: 'conversation-$id',
    isRead: isRead,
    createdAt: DateTime.utc(2026, 11, day),
  );
}
