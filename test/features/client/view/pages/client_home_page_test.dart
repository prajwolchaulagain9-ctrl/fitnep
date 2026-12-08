import 'package:fitnep/model/onboarding/onboarding_journey.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';

import '../../../../support/offline_hosted_session.dart';

import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart' show fitTabBadgeKey;
import 'package:fitnep/repo/health_assessment/client_intake_remote_datasource.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'the dashboard hides the intake card after a successful submission',
    (tester) async {
      final workspace = _DraftIntake();
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          offlineHostedSessionOverride,
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
            ),
          ),
          clientOnboardingJourneyProvider.overrideWith(
            (ref, uid) async => _journey(submitted: workspace.latest != null),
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
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final intakeCard = find.text('Health intake');
      await tester.scrollUntilVisible(intakeCard.hitTestable(), 200);
      await tester.pumpAndSettle();
      await tester.tap(intakeCard);
      await tester.pumpAndSettle();
      final submit = find.text('Submit intake');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Health intake submitted.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('Health intake'), findsNothing);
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
      retry: (_, _) => null,
      overrides: [
        offlineHostedSessionOverride,
        clientOnboardingProgressProvider.overrideWith(
          (ref, uid) async => const ClientOnboardingProgress(
            status: ClientOnboardingStatus.completed,
            heightCm: 170,
            weightKg: 68.4,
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
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('FitNEP'), findsOneWidget);
    // The setup weight shows on the Home weight tile.
    expect(
      find.descendant(
        of: find.byKey(const Key('client_home_weight_tile')),
        matching: find.text('68.4 kg'),
      ),
      findsOneWidget,
    );
    expect(find.text('Health intake'), findsNothing);
    expect(find.byKey(ClientHomePage.notificationButtonKey), findsOneWidget);
    expect(find.byKey(ClientHomePage.notificationBadgeKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(ClientHomePage.notificationBadgeKey),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    // The bell's tooltip carries the unread count.
    expect(find.byTooltip('Notifications, 2 unread'), findsOneWidget);
    // The Notifications tab shows the same unread count.
    expect(
      find.byKey(fitTabBadgeKey(const ValueKey('client_tab_notifications'))),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // The Home keeps the barsha design: no preview cards, nutrition tip or
    // extra app-bar actions; sign-out stays in the drawer and Profile tab.
    for (final label in [
      'Today’s meals',
      'Device activity',
      'Water intake',
      'Nutrition tip',
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(find.byTooltip('Logout'), findsNothing);
    expect(find.byTooltip('My profile'), findsNothing);
    expect(
      tester.widget<ListView>(find.byType(ListView)).physics,
      isA<AlwaysScrollableScrollPhysics>(),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Home'));
    await tester.pumpAndSettle();

    final scrollController = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final scrolledOffset = scrollController.offset;
    expect(scrolledOffset, greaterThan(0));
    expect(find.byType(ClientBottomNavigation), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Home'));
    await tester.pumpAndSettle();
    expect(scrollController.offset, 0);
    expect(
      router.routeInformationProvider.value.uri.path,
      AppRoutes.clientHome,
    );

    await tester.tap(find.byKey(ClientHomePage.notificationButtonKey));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsPage), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Notifications'), findsOneWidget);
    expect(find.byType(ClientBottomNavigation), findsOneWidget);
    expect(find.text('Intake information requested'), findsOneWidget);
    expect(find.text('Synthetic clarification note'), findsNothing);

    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();

    expect(repository.markAllCalls, 1);
    expect(find.text('0 unread'), findsOneWidget);

    await tester.tap(find.text('Intake information requested'));
    await tester.pumpAndSettle();
    expect(find.text('Your intake form'), findsOneWidget);
    expect(find.text('Pending information'), findsOneWidget);
    expect(find.text('Synthetic clarification note'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ClientHomePage), findsOneWidget);
    expect(find.byKey(ClientHomePage.notificationBadgeKey), findsNothing);

    tester.view.physicalSize = const Size(800, 900);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    // On wide screens the content is at most 720 px wide and centred.
    final wide = tester.widget<ListView>(find.byType(ListView));
    expect((wide.padding! as EdgeInsets).left, 40);
    expect((wide.padding! as EdgeInsets).right, 40);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom navigation adapts to light and dark appearance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final navigated = <ClientTab>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [unreadNotificationCountProvider.overrideWithValue(0)],
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              bottomNavigationBar: ClientBottomNavigation(
                onNavigate: navigated.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final colors = mode == ThemeMode.dark
          ? AppTheme.dark.colorScheme
          : AppTheme.light.colorScheme;
      final bar = find.byType(ClientBottomNavigation);
      final surface = tester.widget<DecoratedBox>(
        find.descendant(of: bar, matching: find.byType(DecoratedBox)).first,
      );
      expect((surface.decoration as BoxDecoration).color, colors.surface);
      final home = find.widgetWithText(TextButton, 'Home');
      final style = tester.widget<TextButton>(home).style!;
      expect(style.foregroundColor!.resolve({}), colors.primary);
      expect(style.backgroundColor!.resolve({}), colors.primaryContainer);
      for (final label in ['Pro', 'Explore', 'Store', 'Tools']) {
        expect(find.text(label), findsNothing);
      }
      for (final tab in ClientTab.values.skip(1)) {
        final finder = find.widgetWithText(TextButton, tab.label);
        final button = tester.widget<TextButton>(finder);
        expect(button.onPressed, isNotNull);
        expect(
          button.style!.foregroundColor!.resolve({}),
          colors.onSurfaceVariant,
        );
        await tester.tap(finder);
      }
      expect(navigated, ClientTab.values.skip(1).toList());
      expect(tester.getBottomLeft(home).dy, lessThanOrEqualTo(640 - 24));
      expect(tester.takeException(), isNull);
    }
  });
}

class _DraftIntake extends Fake implements IntakeWorkspaceRepository {
  static const _answers = {
    IntakeField.fullName: 'Saved Name',
    IntakeField.contactPhone: '+977 9800000000',
    IntakeField.contactEmail: 'client@example.test',
    IntakeField.gender: 'Male',
    IntakeField.currentCountry: 'Nepal',
    IntakeField.emergencyContactPhone: '+977 9800000001',
    IntakeField.packageChoice: 'basic',
    IntakeField.height: '175',
    IntakeField.weight: '70',
    IntakeField.goals: 'Improve endurance',
    IntakeField.medicalHistory: 'None',
    IntakeField.allergies: 'None',
    IntakeField.restrictions: 'None',
    IntakeField.foodPreferences: 'Rice',
    IntakeField.dietaryPreference: 'Vegetarian',
    IntakeField.mealTypes: 'Breakfast, Lunch',
    IntakeField.dailyCookingTime: '2',
    IntakeField.canCookDaily: 'Yes',
    IntakeField.mealComplexity: 'Simple',
    IntakeField.repeatMeals: 'Yes',
    IntakeField.cookLunchDinner: 'No',
    IntakeField.dislikedFoods: 'None',
    IntakeField.twoDayFoodIntakeLog: 'Sample routine',
    IntakeField.dailyEnergyLevels: 'Medium',
    IntakeField.dailyWaterIntake: '2',
    IntakeField.averageSleepHours: '7',
    IntakeField.dailyActivityLevel: 'High',
    IntakeField.workoutFrequency: '3',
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

ClientOnboardingJourney _journey({required bool submitted}) =>
    ClientOnboardingJourney(
      steps: [
        ClientOnboardingStep(
          key: 'registration',
          label: 'Registration',
          state: OnboardingStepState.completed,
        ),
        ClientOnboardingStep(
          key: 'package',
          label: 'Package Selection',
          state: OnboardingStepState.completed,
        ),
        ClientOnboardingStep(
          key: 'payment',
          label: 'Payment',
          state: OnboardingStepState.completed,
        ),
        ClientOnboardingStep(
          key: 'intake',
          label: 'Intake Submission',
          state: submitted
              ? OnboardingStepState.completed
              : OnboardingStepState.inProgress,
        ),
        ClientOnboardingStep(
          key: 'consultation',
          label: 'Consultation',
          state: OnboardingStepState.notStarted,
        ),
        ClientOnboardingStep(
          key: 'plan',
          label: 'Diet Plan',
          state: OnboardingStepState.locked,
        ),
      ],
      currentStepKey: submitted ? 'consultation' : 'intake',
      completedCount: submitted ? 4 : 3,
      total: 6,
    );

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
