import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/diet_plan.dart';
import 'package:fitnep/model/client/client_engagement.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/onboarding/onboarding_journey.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/client/client_engagement.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';

import '../../../../support/fake_water_server.dart';
import '../../../../support/offline_hosted_session.dart';

import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_meals_page.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/client/widgets/food_alternatives.dart';
import 'package:fitnep/view/theme/app_theme.dart';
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
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    "Given the Home page, when the intake and onboarding cards complete, then each card hides",
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final workspace = _DraftIntake();
      var published = false;
      Completer<void>? pendingJourney;
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          offlineHostedSessionOverride,
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
            ),
          ),
          clientOnboardingJourneyProvider.overrideWith((ref, uid) async {
            await pendingJourney?.future;
            return _journey(
              submitted: workspace.latest != null,
              published: published,
            );
          }),
          clientEngagementProvider.overrideWith(
            (ref, uid) async => ClientEngagement.fromJson(engagementJson()),
          ),
          registrationAcceptedProvider.overrideWith((ref, uid) async => true),
          clientMeasurementHistoryProvider.overrideWith(
            (ref, uid) async => [
              if (workspace.savedWeight case final weight?)
                MeasurementEntry(
                  recordedAt: DateTime.utc(2026),
                  weightKg: weight,
                ),
            ],
          ),
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'authenticated-client',
              role: FitNepRole.client,
              auditRead: false,
              paymentsVerify: false,
              plansReview: false,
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
      // The health cards, then badges, goals and streak, then the rest
      // (owner decision, 2026-12-26).
      final tops = [
        for (final finder in [
          find.text('Health overview'),
          find.byKey(const Key('client_home_bmi_tile')),
          find.text('Achievement badges'),
          find.text('Today’s goals'),
          find.text('Daily streak'),
          find.text('Onboarding progress'),
        ])
          tester.getTopLeft(finder).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(tops.toSet(), hasLength(tops.length));

      final intakeCard = find.text('Health intake');
      await tester.scrollUntilVisible(
        intakeCard.hitTestable(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(intakeCard);
      await tester.pumpAndSettle();
      final submit = find.text('Submit intake');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Health intake submitted.'), findsOneWidget);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('Health intake'), findsNothing);
      expect(find.text('4 of 6 steps completed.'), findsOneWidget);

      published = true;
      await container.refresh(
        clientOnboardingJourneyProvider('authenticated-client').future,
      );
      await tester.pumpAndSettle();
      expect(find.text('Onboarding progress'), findsNothing);
      expect(find.text('All 6 steps completed.'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('client_tab_supportChat')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsNothing);

      final reload = Completer<void>();
      pendingJourney = reload;
      await tester.tap(find.byKey(const ValueKey('client_tab_home')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(
        container
            .read(clientOnboardingJourneyProvider('authenticated-client'))
            .isLoading,
        isTrue,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      reload.complete();
      await tester.pumpAndSettle();
      expect(find.text('Onboarding progress'), findsNothing);

      router.push(AppRoutes.clientWellness);
      await tester.pumpAndSettle();
      final update = find.text('Update measurements');
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();
      expect(find.text('Step 1 of 4'), findsOneWidget);
      final weightField = find.byKey(const ValueKey('weight_kg'));
      await tester.ensureVisible(weightField);
      await tester.enterText(weightField, '72');
      for (var step = 0; step < 3; step++) {
        final next = find.text('Next');
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
      }
      final save = find.text('Submit updated intake');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Progress'), findsOneWidget);
      expect(find.text('Weight · 72 kg'), findsOneWidget);
    },
  );

  testWidgets(
    "Given the client home page, when the user opens notifications or a pending intake request, then the target opens",
    (tester) async {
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
      ClientMealSchedule latestMeals = _noMealSchedule;
      var mealLoads = 0;
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          offlineHostedSessionOverride,
          clientDailyMealsProvider.overrideWith((ref, uid) async {
            mealLoads++;
            return latestMeals;
          }),
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
              heightCm: 175,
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
              plansReview: false,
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
          packagePurchaseRepositoryProvider.overrideWithValue(
            _EmptyPurchases(),
          ),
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

      expect(find.text('FitNep'), findsNWidgets(2));
      // The setup weight shows on the Home weight tile.
      expect(
        find.descendant(
          of: find.byKey(const Key('client_home_weight_tile')),
          matching: find.text('68.4 kg'),
        ),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('68.4 kg').hitTestable(),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('68.4 kg').hitTestable(), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);
      expect(mealLoads, 0);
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
      // Notifications are no longer a tab, so the bell is the only badge.
      expect(
        find.byKey(const ValueKey('client_tab_notifications')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // The dashboard excludes preview cards and the nutrition tip.
      for (final label in [
        'Today’s meals',
        'Device activity',
        'Water intake',
        'Nutrition tip',
      ]) {
        expect(find.text(label), findsNothing);
      }
      // The bell, profile avatar and sign-out sit together at the top right.
      final profile = find.byKey(ClientHomePage.profileButtonKey);
      expect(profile.hitTestable(), findsOneWidget);
      expect(find.byTooltip('Profile'), findsOneWidget);
      expect(
        tester.getCenter(profile).dx,
        greaterThan(
          tester.getCenter(find.byKey(ClientHomePage.notificationButtonKey)).dx,
        ),
      );
      final signOut = find.byKey(ClientHomePage.signOutButtonKey);
      expect(signOut.hitTestable(), findsOneWidget);
      expect(find.byTooltip('Sign out'), findsOneWidget);
      expect(
        tester.getCenter(signOut).dx,
        greaterThan(tester.getCenter(profile).dx),
      );
      expect(find.byTooltip('Privacy preferences'), findsNothing);
      expect(find.byTooltip('Open navigation menu'), findsNothing);
      expect(find.byType(Drawer), findsNothing);
      expect(
        tester.widget<ListView>(find.byType(ListView).first).physics,
        isA<AlwaysScrollableScrollPhysics>(),
      );
      final homeTab = find.byKey(const ValueKey('client_tab_home'));
      await tester.tap(homeTab);
      await tester.pumpAndSettle();

      final dashboard = find.byType(ListView).first;
      final scrollController = tester.widget<ListView>(dashboard).controller!;
      await tester.drag(dashboard, const Offset(0, -300));
      await tester.pumpAndSettle();
      final scrolledOffset = scrollController.offset;
      expect(scrolledOffset, greaterThan(0));
      expect(find.byType(ClientBottomNavigation), findsOneWidget);
      await tester.tap(homeTab);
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
      final wide = tester.widget<ListView>(find.byType(ListView).first);
      expect((wide.padding! as EdgeInsets).left, 40);
      expect((wide.padding! as EdgeInsets).right, 40);
      final darkHeader = tester.widget<AppBar>(find.byType(AppBar));
      expect(
        Theme.of(tester.element(find.byWidget(darkHeader))).brightness,
        Brightness.dark,
      );

      // Meals is no longer on Home; it opens from My Plan (covered in
      // client_tab_navigation_test). Open its route directly here.
      expect(find.widgetWithText(ListTile, 'Meals'), findsNothing);
      unawaited(router.push(AppRoutes.clientMeals));
      await tester.pumpAndSettle();
      expect(find.byType(ClientMealsPage), findsOneWidget);
      expect(find.text('No meals scheduled'), findsOneWidget);
      expect(mealLoads, 1);
      for (final tooltip in ['Previous day', 'Next day']) {
        expect(
          tester.widget<IconButton>(_mealDateControl(tooltip)).onPressed,
          isNull,
        );
      }
      latestMeals = clientMealScheduleFromJson(
        _dailyMealsResponse(_mealToday, {'meal-1': 'logged'}),
      );
      expect(find.text('Followed'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Followed').hitTestable(),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Followed'), findsOneWidget);
      expect(mealLoads, 2);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);
      expect(find.text('Followed'), findsNothing);
      expect(mealLoads, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given daily meals fail to load, when the user retries, then the meals show with times and portions",
    (tester) async {
      final repository = _MealPlanRepository(deferLoads: true);
      await _openDailyMeals(tester, repository);
      expect(find.text('Loading meals…'), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);
      repository.requests.single.completeError(
        StateError('Network unavailable'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not load meals.'), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text('Loading meals…'), findsOneWidget);
      expect(repository.requests, hasLength(2));
      repository.finishLoad();
      await tester.pumpAndSettle();

      final breakfast = tester.getTopLeft(find.text('Breakfast')).dy;
      final snack = tester.getTopLeft(find.text('Snack')).dy;
      final dinner = tester.getTopLeft(find.text('Dinner')).dy;
      expect(breakfast, lessThan(snack));
      expect(snack, lessThan(dinner));
      expect(find.text('7:30 AM'), findsOneWidget);
      expect(find.text('7:15 PM'), findsOneWidget);
      expect(find.text('Oats · 1 bowl'), findsOneWidget);
      expect(find.text('Milk · 200ml'), findsOneWidget);
      expect(find.text('Rice · 150g'), findsOneWidget);
    },
  );

  for (final (status, help) in const [
    (null, 'Check your internet connection and try again.'),
    (401, 'Your session has ended. Please sign in again.'),
    (403, 'Your account does not have access to these meals.'),
    (
      404,
      'The connected server does not support daily meals. Contact support.',
    ),
    (
      503,
      'The meal service is temporarily unavailable. Please try again later.',
    ),
    (200, 'The server returned an unexpected meal schedule.'),
  ]) {
    testWidgets(
      "Given daily meals return API failure ($status), when the page shows it, then the user can retry",
      (tester) async {
        final dio = Dio(BaseOptions(baseUrl: 'https://meals.example.test/'));
        addTearDown(dio.close);
        ApiClient(
          tokenStorage: _MealTokenStorage(),
          sessionId: () async => 'private-test-session',
          dio: dio,
        );
        var requests = 0;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              expect(options.path, 'clients/authenticated-client/daily-meals');
              expect(options.method, 'GET');
              expect(options.queryParameters, isEmpty);
              expect(
                options.headers['Authorization'],
                'Bearer private-test-token',
              );
              expect(
                options.headers['X-FitNEP-Session'],
                'private-test-session',
              );
              if (requests > 1 || status == 200) {
                handler.resolve(
                  Response<Map<String, dynamic>>(
                    requestOptions: options,
                    statusCode: 200,
                    data: {
                      'data': requests == 1
                          ? <String, dynamic>{}
                          : _dailyMealsResponse(_mealToday, {}),
                    },
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: status == null
                      ? DioExceptionType.connectionError
                      : DioExceptionType.badResponse,
                  response: status == null
                      ? null
                      : Response<Map<String, dynamic>>(
                          requestOptions: options,
                          statusCode: status,
                          data: {'error': 'private-test-response'},
                        ),
                ),
              );
            },
          ),
        );
        final log = <String?>[];
        final originalPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) => log.add(message);
        try {
          await _openDailyMeals(
            tester,
            AuthorizationRepository(dio, _MealFirestore()),
          );
          await tester.pumpAndSettle();
        } finally {
          debugPrint = originalPrint;
        }

        expect(find.text('Could not load meals.'), findsOneWidget);
        expect(find.text(help), findsOneWidget);
        expect(find.text('No meals scheduled'), findsNothing);
        expect(log.join('\n'), contains('GET /clients/:id/daily-meals failed'));
        expect(log.join('\n'), isNot(contains('private-test-')));
        expect(log.join('\n'), isNot(contains('authenticated-client')));

        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(requests, 2);
        expect(find.text('Could not load meals.'), findsNothing);
        expect(find.text('Breakfast'), findsOneWidget);
        expect(find.text('7:30 AM'), findsOneWidget);
      },
    );
  }

  testWidgets(
    "Given the Meals screen, when it opens, then only it loads and displays the schedule",
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final schedule = {
        'scheduled_date': _mealToday,
        'today': _mealToday,
        'day': 1,
        'plan_period': {'start': _mealToday, 'end': _mealToday},
        'plan': {
          'id': 'tracking-plan',
          'version': 2,
          'days': [
            {
              'meals': [
                for (var number = 1; number <= 6; number++)
                  {
                    'title': 'Meal $number',
                    'items': [
                      {
                        'food_id': number == 6
                            ? 'custom-${'a' * 64}'
                            : 'oatmeal-dry',
                        'name': 'Oats',
                        'amount': number * 10,
                        'unit': 'g',
                      },
                    ],
                  },
              ],
            },
          ],
        },
      };
      final repository = _MealPlanRepository(todaySchedule: schedule);
      repository.statuses['meal-4'] = 'logged';
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          offlineHostedSessionOverride,
          authorizationRepositoryProvider.overrideWithValue(repository),
          clientOnboardingProgressProvider.overrideWith(
            (ref, uid) async => const ClientOnboardingProgress(
              status: ClientOnboardingStatus.completed,
            ),
          ),
          clientOnboardingJourneyProvider.overrideWith(
            (ref, uid) async => _journey(submitted: true),
          ),
          registrationAcceptedProvider.overrideWith((ref, uid) async => true),
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'authenticated-client',
              role: FitNepRole.client,
              auditRead: false,
              paymentsVerify: false,
              plansReview: false,
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(
            _FakeNotificationRepository([]),
          ),
          packagePurchaseRepositoryProvider.overrideWithValue(
            _EmptyPurchases(),
          ),
          ownClientIntakeProvider('authenticated-client').overrideWith(
            (ref) async => const ClientIntake(
              clientId: 'authenticated-client',
              allergies: [],
              medicalConditions: [],
              sections: [],
              status: ClientIntakeStatus.submitted,
              submittedAt: null,
              updatedAt: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider)
        ..go(AppRoutes.clientHome);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.light,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Meals is no longer on Home; it opens from My Plan (covered in
      // client_tab_navigation_test). Home itself loads no meals.
      expect(find.widgetWithText(ListTile, 'Meals'), findsNothing);
      expect(find.text('Meal 1'), findsNothing);
      expect(find.text('Daily adherence'), findsNothing);
      expect(_mealDateControl('Next day'), findsNothing);
      expect(repository.loads, 0);

      unawaited(router.push(AppRoutes.clientMeals));
      await tester.pumpAndSettle();

      expect(find.byType(ClientMealsPage), findsOneWidget);
      expect(find.text('Total meals: 6'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 5'), findsOneWidget);
      expect(find.text('Meal 5'), findsOneWidget);
      expect(find.text('Followed'), findsOneWidget);
      expect(find.text('Daily adherence'), findsOneWidget);
      expect(find.text('Adherence: 100%'), findsOneWidget);
      expect(repository.loads, 1);

      final markLastMeal = find
          .widgetWithText(OutlinedButton, 'Mark meal status')
          .last;
      await tester.ensureVisible(markLastMeal);
      expect(find.text('Meal 6').hitTestable(), findsOneWidget);
      expect(find.text('Oats \u00b7 60 g'), findsOneWidget);
      final lastMeal = find.byKey(const ValueKey('meal_card_meal-5'));
      await tester.ensureVisible(lastMeal);
      await tester.tap(lastMeal);
      await tester.pumpAndSettle();
      final alternatives = tester.widget<FoodAlternativesButton>(
        find.byType(FoodAlternativesButton),
      );
      expect(alternatives.name, 'Oats');
      expect(alternatives.foodId, 'custom-${'a' * 64}');
      await tester.tap(find.byTooltip('Close meal details'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(markLastMeal);
      await tester.tap(markLastMeal);
      await tester.pumpAndSettle();
      final followed = find.byKey(const ValueKey('meal_status_followed'));
      await tester.ensureVisible(followed);
      await tester.tap(followed);
      await tester.pump();
      final saveMeal = find.byKey(const Key('save_meal_status_button'));
      await tester.ensureVisible(saveMeal);
      await tester.tap(saveMeal);
      await tester.pumpAndSettle();
      expect(repository.writes.single['meal_key'], 'meal-5');
      expect(repository.writes.single['adherence_status'], 'followed');
      expect(repository.loads, 2);
      expect(find.text('Adherence: 100%'), findsOneWidget);
      expect(find.text('Reported meals: 2'), findsOneWidget);
      expect(find.text('Pending meals: 4'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('Meal 1'), findsNothing);
      expect(find.text('Daily adherence'), findsNothing);
      expect(repository.loads, 2);

      unawaited(router.push(AppRoutes.clientMeals));
      await tester.pumpAndSettle();

      expect(find.text('Followed'), findsNWidgets(2));
      expect(find.text('Adherence: 100%'), findsOneWidget);
      expect(repository.loads, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given the meal date controls, when the date changes, then the plan day, meals, and statuses update",
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _MealPlanRepository(deferLoads: true);
      repository.statuses['meal-0'] = 'skipped';
      repository.statuses['meal-99'] = 'logged';
      repository.statusesByDate[_mealYesterday] = {'meal-0': 'logged'};
      repository.statusesByDate[_mealLastDate] = {'meal-0': 'logged'};
      await _openDailyMeals(tester, repository);
      repository.finishLoad();
      await tester.pumpAndSettle();

      final previous = _mealDateControl('Previous day');
      final next = _mealDateControl('Next day');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ClientMealsPage)),
      );
      final selection = clientMealDateProvider('authenticated-client');
      final dailyMeals = clientDailyMealsProvider('authenticated-client');
      final navigation = container.read(selection.notifier);
      Future<void> navigate(Finder control, String date, String label) async {
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pump();
        expect(repository.dates.last, date);
        expect(find.text(label), findsOneWidget);
        expect(find.text('Loading meals…'), findsOneWidget);
        expect(find.text('No meals scheduled'), findsNothing);
        expect(find.text('Daily adherence'), findsNothing);
        expect(find.textContaining('Plan Day'), findsNothing);
        expect(find.byType(StatusChip), findsNothing);
        repository.finishLoad();
        await tester.pumpAndSettle();
      }

      void expectAdherence(int percent, double fraction) {
        expect(find.text('Daily adherence'), findsOneWidget);
        expect(find.text('Adherence: $percent%'), findsOneWidget);
        final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(bar.value, fraction);
      }

      expect(repository.dates.single, isNull);
      expect(find.text('Friday, January 1, 2027'), findsOneWidget);
      expect(find.text('Plan Day 2'), findsOneWidget);
      expect(tester.widget<IconButton>(previous).onPressed, isNotNull);
      expect(tester.widget<IconButton>(next).onPressed, isNotNull);
      expect(find.text('Rice · 150g'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expectAdherence(0, 0);
      expect(find.text('Total meals: 3'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);

      await navigate(previous, _mealYesterday, 'Thursday, December 31, 2026');
      expect(find.text('Plan Day 1'), findsOneWidget);
      expect(tester.widget<IconButton>(previous).onPressed, isNull);
      navigation.step(container.read(dailyMeals), -1);
      expect(container.read(selection), _mealYesterday);
      expect(find.text('Chiura · 1 bowl'), findsOneWidget);
      expect(find.text('Rice · 150g'), findsNothing);
      expect(find.text('Followed'), findsOneWidget);
      expect(find.text('Skipped'), findsNothing);
      expectAdherence(100, 1);
      expect(find.text('Total meals: 1'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 0'), findsOneWidget);

      await navigate(next, _mealToday, 'Friday, January 1, 2027');
      expect(find.text('Plan Day 2'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('Followed'), findsNothing);
      expect(find.text('Mark meal status'), findsNWidgets(2));
      expectAdherence(0, 0);

      await navigate(next, _mealTomorrow, 'Saturday, January 2, 2027');
      expect(find.text('Plan Day 3'), findsOneWidget);
      expect(find.text('Dal · 1 cup'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Mark meal status'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expectAdherence(0, 0);
      expect(find.text('Reported meals: 0'), findsOneWidget);
      expect(find.text('Pending meals: 1'), findsOneWidget);

      await navigate(next, _mealEmptyDate, 'Sunday, January 3, 2027');
      expect(find.text('Plan Day 4'), findsOneWidget);
      expect(find.byIcon(Icons.event_busy_outlined), findsOneWidget);
      expect(find.text('No meals scheduled'), findsOneWidget);
      expect(find.text('Daily adherence'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        find.text('There are no meals assigned to you for this day.'),
        findsOneWidget,
      );
      expect(find.byType(StatusChip), findsNothing);
      expect(tester.widget<IconButton>(previous).onPressed, isNotNull);
      expect(tester.widget<IconButton>(next).onPressed, isNotNull);

      await navigate(next, _mealLastDate, 'Monday, January 4, 2027');
      expect(find.text('Plan Day 5'), findsOneWidget);
      expect(find.text('Roti · 2 pieces'), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);
      expectAdherence(100, 1);
      expect(find.text('Total meals: 2'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 1'), findsOneWidget);
      expect(tester.widget<IconButton>(next).onPressed, isNull);
      navigation.step(container.read(dailyMeals), 1);
      expect(container.read(selection), _mealLastDate);

      await navigate(previous, _mealEmptyDate, 'Sunday, January 3, 2027');
      await navigate(previous, _mealTomorrow, 'Saturday, January 2, 2027');
      expect(find.text('Plan Day 3'), findsOneWidget);
      expect(find.text('Dal · 1 cup'), findsOneWidget);
      expect(find.text('No meals scheduled'), findsNothing);
      expect(find.text('Pending'), findsOneWidget);
      expect(repository.writes, isEmpty);
    },
  );

  testWidgets(
    "Given meal dates around a leap day, when the user steps across the month boundary, then the dates step correctly",
    (tester) async {
      final repository = _MealPlanRepository(deferLoads: true);
      await _openDailyMeals(tester, repository);
      const dates = ['2028-02-28', '2028-02-29', '2028-03-01'];
      final next = _mealDateControl('Next day');
      for (final (index, date) in dates.indexed) {
        if (index > 0) {
          await tester.tap(next);
          await tester.pump();
          expect(repository.dates.last, date);
        }
        repository.requests.last.complete({
          'scheduled_date': date,
          'today': dates.first,
          'plan_period': {'start': dates.first, 'end': dates.last},
          'day': index + 1,
          'plan': null,
        });
        await tester.pumpAndSettle();
        expect(find.text('Plan Day ${index + 1}'), findsOneWidget);
      }
      expect(tester.widget<IconButton>(next).onPressed, isNull);
    },
  );

  for (final (period, marker, message) in const [
    (
      {'start': _mealTomorrow, 'end': _mealEmptyDate},
      'plan_not_started',
      'Your diet plan has not started yet.',
    ),
    (
      {'start': _mealToday, 'end': _mealLastDate},
      'plan_not_started',
      'Your diet plan has not started yet.',
    ),
    (
      {'start': _mealYesterday, 'end': _mealYesterday},
      null,
      'Your diet plan has ended.',
    ),
    (
      null,
      'plan_start_unavailable',
      'Your diet plan start date is unavailable.',
    ),
  ]) {
    testWidgets(
      "Given an active plan period, when the user tries to navigate outside it, then navigation is blocked: $period",
      (tester) async {
        final repository = _MealPlanRepository(deferLoads: true);
        await _openDailyMeals(tester, repository);
        repository.requests.single.complete({
          'scheduled_date': _mealToday,
          'today': _mealToday,
          'plan_period': period,
          ?marker: true,
          'plan': null,
        });
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        expect(find.text('No meals scheduled'), findsNothing);
        expect(find.textContaining('Plan Day'), findsNothing);
        expect(find.byType(StatusChip), findsNothing);
        for (final tooltip in ['Previous day', 'Next day']) {
          expect(
            tester.widget<IconButton>(_mealDateControl(tooltip)).onPressed,
            isNull,
          );
        }
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ClientMealsPage)),
        );
        final selection = clientMealDateProvider('authenticated-client');
        final schedule = container.read(
          clientDailyMealsProvider('authenticated-client'),
        );
        container.read(selection.notifier)
          ..step(schedule, -1)
          ..step(schedule, 1);
        expect(container.read(selection), isNull);
      },
    );
  }

  testWidgets(
    "Given a meal, when it is selected, then details and all four status choices show",
    (tester) async {
      final repository = _MealPlanRepository();
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('meal_card_meal-1'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(find.text('Meal details'), findsOneWidget);
      expect(find.text('Scheduled time: 7:30 AM'), findsOneWidget);
      expect(find.text('Recommended foods'), findsOneWidget);
      expect(find.text('Oats · 1 bowl'), findsNWidgets(2));
      expect(find.text('Milk · 200ml'), findsNWidgets(2));
      expect(find.text('Current status'), findsOneWidget);
      expect(find.byKey(const Key('mark_meal_status_button')), findsOneWidget);

      final mark = find.byKey(const Key('mark_meal_status_button'));
      await tester.ensureVisible(mark);
      await tester.tap(mark);
      await tester.pumpAndSettle();

      for (final (label, help) in const [
        ('Followed', 'You ate the meal as planned.'),
        ('Partly followed', 'You ate some of it or changed the portions.'),
        ('Replaced', 'You ate a different food or meal instead.'),
        ('Skipped', 'You did not eat this meal.'),
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(find.text(help), findsOneWidget);
      }
      expect(find.byKey(const Key('meal_note_field')), findsOneWidget);
    },
  );

  for (final (adherence, apiValue, legacyStatus, label, percent) in const [
    ('followed', 'followed', 'logged', 'Followed', 100),
    ('partlyFollowed', 'partly_followed', 'logged', 'Partly followed', 50),
    ('replaced', 'replaced', 'logged', 'Replaced', 50),
    ('skipped', 'skipped', 'skipped', 'Skipped', 0),
  ]) {
    testWidgets(
      "Given no photo or note, when the user saves $adherence, then the status is saved",
      (tester) async {
        final repository = _MealPlanRepository();
        await _openDailyMeals(tester, repository);
        await tester.pumpAndSettle();
        expect(find.text('Pending'), findsNWidgets(3));

        await _saveMealStatus(tester, 'meal-1', apiValue);

        final write = repository.writes.single;
        expect(write['meal_key'], 'meal-1');
        expect(write['status'], legacyStatus);
        expect(write['tracking_state'], 'logged');
        expect(write['adherence_status'], apiValue);
        expect(write.containsKey('note'), isFalse);
        expect(write.containsKey('photo_url'), isFalse);
        expect(write['edit'], isNull);
        expect(find.text('Meal saved as $label.'), findsOneWidget);
        expect(find.text(label), findsOneWidget);
        expect(find.text('Pending'), findsNWidgets(2));
        expect(find.text('Total meals: 3'), findsOneWidget);
        expect(find.text('Reported meals: 1'), findsOneWidget);
        expect(find.text('Pending meals: 2'), findsOneWidget);
        expect(find.text('Adherence: $percent%'), findsOneWidget);
        final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(bar.value, percent / 100);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given a blank note and no photo, when the user saves Followed, then the status is saved",
    (tester) async {
      final repository = _MealPlanRepository();
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      await _saveMealStatus(tester, 'meal-1', 'followed', note: '   ');

      final write = repository.writes.single;
      expect(write['adherence_status'], 'followed');
      expect(write.containsKey('note'), isFalse);
      expect(write.containsKey('photo_url'), isFalse);
      expect(find.text('Meal saved as Followed.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a saved meal, when the user edits it, then the status and note update",
    (tester) async {
      final repository = _MealPlanRepository();
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      await _saveMealStatus(
        tester,
        'meal-1',
        'partly_followed',
        note: 'Ate half the rice.',
      );
      expect(repository.writes.single['note'], 'Ate half the rice.');
      expect(find.text('Partly followed'), findsOneWidget);
      expect(find.text('Adherence: 50%'), findsOneWidget);
      final edit = find.byKey(const ValueKey('edit_meal_meal-1'));
      expect(edit, findsOneWidget);

      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.text('Current status'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('meal_status_replaced')),
        findsOneWidget,
      );

      final replaced = find.byKey(const ValueKey('meal_status_replaced'));
      await tester.ensureVisible(replaced);
      await tester.tap(replaced);
      await tester.pump();
      final note = find.byKey(const Key('meal_note_field'));
      await tester.ensureVisible(note);
      await tester.enterText(note, 'Swapped for dal bhat.');
      final save = find.byKey(const Key('save_meal_status_button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(repository.writes, hasLength(2));
      final editWrite = repository.writes.last;
      expect(editWrite['edit'], isTrue);
      expect(editWrite['adherence_status'], 'replaced');
      expect(editWrite['note'], 'Swapped for dal bhat.');
      expect(find.text('Meal updated to Replaced.'), findsOneWidget);
      expect(find.text('Replaced'), findsOneWidget);
      expect(find.text('Partly followed'), findsNothing);
      expect(find.text('Adherence: 50%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a reported meal, when its status changes, then adherence recalculates immediately",
    (tester) async {
      final repository = _MealPlanRepository(deferLoads: true);
      await _openDailyMeals(tester, repository);
      repository.finishLoad();
      await tester.pumpAndSettle();

      expect(find.text('Adherence: 0%'), findsOneWidget);
      expect(find.text('Reported meals: 0'), findsOneWidget);
      expect(find.text('Pending meals: 3'), findsOneWidget);

      await _saveMealStatus(tester, 'meal-1', 'followed');
      expect(find.text('Adherence: 100%'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);

      final edit = find.byKey(const ValueKey('edit_meal_meal-1'));
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final skipped = find.byKey(const ValueKey('meal_status_skipped'));
      await tester.ensureVisible(skipped);
      await tester.tap(skipped);
      await tester.pump();
      final save = find.byKey(const Key('save_meal_status_button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('Adherence: 0%'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);

      repository.finishLoad();
      await tester.pumpAndSettle();
      expect(find.text('Adherence: 0%'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a meal being tracked, when the user cancels, then the meal stays pending",
    (tester) async {
      final repository = _MealPlanRepository();
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final mark = find.byKey(const ValueKey('mark_meal_meal-1'));
      await tester.ensureVisible(mark);
      await tester.tap(mark);
      await tester.pumpAndSettle();
      final skipped = find.byKey(const ValueKey('meal_status_skipped'));
      await tester.ensureVisible(skipped);
      await tester.tap(skipped);
      await tester.pump();
      final cancel = find.text('Cancel');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();

      expect(find.text('Meal details'), findsNothing);
      expect(repository.writes, isEmpty);
      expect(repository.statuses, isEmpty);
      expect(find.text('Pending'), findsNWidgets(3));
    },
  );

  testWidgets(
    "Given a meal save fails, when the failure returns, then the meal stays pending and is not sent twice",
    (tester) async {
      final gate = Completer<void>();
      final repository = _MealPlanRepository()..writeGate = gate;
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final mark = find.byKey(const ValueKey('mark_meal_meal-1'));
      await tester.ensureVisible(mark);
      await tester.tap(mark);
      await tester.pumpAndSettle();
      final skipped = find.byKey(const ValueKey('meal_status_skipped'));
      await tester.ensureVisible(skipped);
      await tester.tap(skipped);
      await tester.pump();
      final save = find.byKey(const Key('save_meal_status_button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.tap(save, warnIfMissed: false);
      await tester.pump();

      expect(repository.writes, hasLength(1));
      expect(find.text('Saving…'), findsOneWidget);
      repository.writeGate = null;
      gate.completeError(StateError('Network unavailable'));
      await tester.pumpAndSettle();

      expect(repository.statuses, isEmpty);
      expect(
        find.text(
          'Could not save this meal. Check your connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reported meals: 0'), findsOneWidget);
      expect(find.text('Pending meals: 3'), findsOneWidget);
      expect(find.text('Adherence: 0%'), findsOneWidget);

      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.writes, hasLength(2));
      expect(find.text('Meal saved as Skipped.'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);
      expect(find.text('Adherence: 0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given saved meals, when they show, then they show their status and an edit action",
    (tester) async {
      final repository = _MealPlanRepository();
      repository.statuses['meal-1'] = 'logged';
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      expect(find.text('Followed'), findsOneWidget);
      expect(find.byKey(const ValueKey('edit_meal_meal-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('mark_meal_meal-2')), findsOneWidget);
      expect(find.text('Pending'), findsNWidgets(2));
    },
  );

  testWidgets(
    "Given the edit window has closed, when the page shows, then a clear notice appears and saved records stay",
    (tester) async {
      final repository = _MealPlanRepository();
      repository.statusesByDate[_mealYesterday] = {'meal-0': 'logged'};
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final previous = _mealDateControl('Previous day');
      await tester.ensureVisible(previous);
      await tester.tap(previous);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('meal_edit_window_notice')), findsOneWidget);
      expect(find.textContaining('edit window has closed'), findsOneWidget);
      expect(find.text('Followed'), findsOneWidget);
      expect(find.byKey(const ValueKey('edit_meal_meal-0')), findsNothing);
      expect(find.byKey(const ValueKey('mark_meal_meal-1')), findsNothing);

      final card = find.byKey(const ValueKey('meal_card_meal-0'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('meal_sheet_read_only_notice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('edit_meal_status_button')), findsNothing);
      expect(find.byKey(const Key('mark_meal_status_button')), findsNothing);
    },
  );

  testWidgets(
    "Given a save is rejected by the edit window, when the server message returns, then the server edit-window message shows",
    (tester) async {
      final repository = _MealPlanRepository()
        ..writeError = const AuthorizationFailure(
          'The edit window for this meal has closed. Meals can be edited only on the scheduled day in Nepal time.',
        );
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      await _saveMealStatus(tester, 'meal-1', 'skipped');

      expect(
        find.text(
          'The edit window for this meal has closed. Meals can be edited only on the scheduled day in Nepal time.',
        ),
        findsOneWidget,
      );
      expect(repository.statuses, isEmpty);
      expect(find.byKey(const Key('save_meal_status_button')), findsOneWidget);
    },
  );

  testWidgets(
    "Given light and dark appearance, when bottom navigation renders, then it adapts to each appearance",
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final reducedMotion = mode == ThemeMode.dark;
        final navigated = <ClientTab>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [unreadNotificationCountProvider.overrideWithValue(0)],
            child: MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: reducedMotion,
                ),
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
        final capsule = tester.widget<DecoratedBox>(
          find.descendant(of: bar, matching: find.byKey(fitTabBarCapsuleKey)),
        );
        expect(
          (capsule.decoration as ShapeDecoration).color,
          mode == ThemeMode.dark ? colors.surfaceContainerLow : colors.surface,
        );
        final home = find.widgetWithText(TextButton, 'Home');
        final style = tester.widget<TextButton>(home).style!;
        final ink = style.foregroundColor!.resolve({})!;
        final fill = style.backgroundColor!.resolve({})!;
        // White on the brand green, or sage on deep sage in dark mode.
        final dark = mode == ThemeMode.dark;
        expect(ink, Color(dark ? 0xFF9BD7B8 : 0xFFF9FAF3));
        expect(fill, Color(dark ? 0xFF25302C : 0xFF52613B));
        final pressedFill = Color.alphaBlend(
          style.overlayColor!.resolve({WidgetState.pressed})!,
          fill,
        );
        final luminances = [
          ink.computeLuminance(),
          pressedFill.computeLuminance(),
        ]..sort();
        expect(
          (luminances.last + .05) / (luminances.first + .05),
          greaterThanOrEqualTo(4.5),
        );
        for (final label in ['Pro', 'Store', 'Tools', 'Notifications']) {
          expect(find.text(label), findsNothing);
        }
        expect(find.bySemanticsLabel('Support Chat'), findsOneWidget);
        expect(find.bySemanticsLabel('Explore'), findsNothing);
        for (final tab in ClientTab.values.skip(1)) {
          expect(find.text(tab.label), findsNothing);
          final finder = find.byKey(ValueKey('client_tab_${tab.name}'));
          final button = tester.widget<TextButton>(
            find.descendant(of: finder, matching: find.byType(TextButton)),
          );
          expect(button.onPressed, isNotNull);
          expect(
            button.style!.foregroundColor!.resolve({}),
            colors.onSurfaceVariant,
          );
          await tester.tap(finder);
        }
        expect(navigated, ClientTab.values.skip(1).toList());
        expect(tester.getBottomLeft(home).dy, lessThanOrEqualTo(640 - 24));
        expect(tester.getSize(home).shortestSide, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      }
    },
  );
}

Finder _mealDateControl(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

Future<void> _saveMealStatus(
  WidgetTester tester,
  String mealKey,
  String apiValue, {
  String? note,
}) async {
  final mark = find.byKey(ValueKey('mark_meal_$mealKey'));
  await tester.ensureVisible(mark);
  await tester.tap(mark);
  await tester.pumpAndSettle();
  final option = find.byKey(ValueKey('meal_status_$apiValue'));
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pump();
  if (note != null) {
    final field = find.byKey(const Key('meal_note_field'));
    await tester.ensureVisible(field);
    await tester.enterText(field, note);
  }
  final save = find.byKey(const Key('save_meal_status_button'));
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

Future<void> _openDailyMeals(
  WidgetTester tester,
  AuthorizationRepository repository,
) => tester.pumpWidget(
  ProviderScope(
    overrides: [authorizationRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(
      theme: AppTheme.light,
      home: const ClientMealsPage(clientId: 'authenticated-client'),
    ),
  ),
);

const _mealYesterday = '2026-12-31';
const _mealToday = '2027-01-01';
const _mealTomorrow = '2027-01-02';
const _mealEmptyDate = '2027-01-03';
const _mealLastDate = '2027-01-04';
const _noMealSchedule = (
  date: _mealToday,
  today: _mealToday,
  period: null,
  planDay: null,
  startUnavailable: false,
  planNotStarted: false,
  day: null,
);

Map<String, dynamic> _dailyMealsResponse(
  String date,
  Map<String, String> statuses,
) => {
  'plan': date == _mealEmptyDate
      ? null
      : {
          'id': 'tracking-plan',
          'version': 2,
          'days': [
            const DietPlanDay(1, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '18:30',
                foods: [DietPlanFood(name: 'Chiura', portion: '1 bowl')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(2, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:15',
                foods: [DietPlanFood(name: 'Rice', portion: '150g')],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.breakfast,
                time: '07:30',
                foods: [
                  DietPlanFood(name: 'Oats', portion: '1 bowl'),
                  DietPlanFood(name: 'Milk', portion: '200ml'),
                ],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.snack,
                time: '16:15',
                foods: [DietPlanFood(name: 'Banana', portion: '1 piece')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(3, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:00',
                foods: [DietPlanFood(name: 'Dal', portion: '1 cup')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(4, []).toJson(),
            const DietPlanDay(5, [
              DietPlanMeal(
                type: DietMealType.lunch,
                time: '12:30',
                foods: [DietPlanFood(name: 'Roti', portion: '2 pieces')],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:00',
                foods: [DietPlanFood(name: 'Dal', portion: '1 cup')],
                notes: '',
              ),
            ]).toJson(),
          ],
        },
  'day':
      [
        _mealYesterday,
        _mealToday,
        _mealTomorrow,
        _mealEmptyDate,
        _mealLastDate,
      ].indexOf(date) +
      1,
  'scheduled_date': date,
  'today': _mealToday,
  'plan_period': {'start': _mealYesterday, 'end': _mealLastDate},
  'statuses': Map<String, dynamic>.of(statuses),
};

class _MealFirestore extends Fake implements FirebaseFirestore {}

class _MealTokenStorage extends Fake implements TokenStorage {
  @override
  String get currentUid => 'authenticated-client';

  @override
  Future<String?> readAccessToken() async => 'private-test-token';
}

class _MealPlanRepository extends Fake implements AuthorizationRepository {
  _MealPlanRepository({this.deferLoads = false, this.todaySchedule});

  final bool deferLoads;
  final Map<String, dynamic>? todaySchedule;
  final requests = <Completer<Map<String, dynamic>>>[];
  final writes = <Map<String, dynamic>>[];
  final statusesByDate = <String, Map<String, String>>{_mealToday: {}};
  final recordsByDate = <String, Map<String, Map<String, dynamic>>>{
    _mealToday: {},
  };
  final dates = <String?>[];
  Map<String, String> get statuses => statusesByDate[_mealToday]!;
  Map<String, Map<String, dynamic>> get records => recordsByDate[_mealToday]!;
  int get loads => dates.length;
  Completer<void>? writeGate;
  Object? writeError;

  void finishLoad() =>
      requests.last.complete(_response(dates.last ?? _mealToday));

  Map<String, dynamic> _response(String date) {
    final records = recordsByDate[date] ?? const {};
    Map<String, dynamic> withRecords(Map<String, dynamic> response) => {
      ...response,
      if (records.isNotEmpty) 'records': records,
    };
    return switch (todaySchedule) {
      final schedule? when date == _mealToday => withRecords({
        ...schedule,
        'statuses': statuses,
      }),
      _ => withRecords(_dailyMealsResponse(date, statusesByDate[date] ?? {})),
    };
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'clients/authenticated-client/daily-meals');
    if (method == 'PUT') {
      final write = Map<String, dynamic>.of(data!);
      expect(write['scheduled_date'], _mealToday);
      writes.add(write);
      if (writeError case final error?) throw error;
      if (writeGate case final gate?) await gate.future;
      final mealKey = write['meal_key'] as String;
      final existing = statuses.containsKey(mealKey);
      final edit = write['edit'] == true;
      final extended = write.containsKey('adherence_status');
      if (existing && !edit) {
        final record = records[mealKey];
        return {
          'status': statuses[mealKey],
          'already_recorded': true,
          if (extended) ...{
            'tracking_state': 'logged',
            'adherence_status':
                record?['adherence_status'] ??
                (statuses[mealKey] == 'skipped' ? 'skipped' : 'followed'),
            'record': ?record,
          },
        };
      }
      final status = write['status'] as String;
      statuses[mealKey] = status;
      if (!extended) {
        return {'status': status, 'already_recorded': existing};
      }
      const timestamp = '2027-01-01T00:00:00.000Z';
      final previous = records[mealKey];
      final record = <String, dynamic>{
        'client_id': 'authenticated-client',
        'plan_id': write['plan_id'],
        'plan_version': write['plan_version'],
        'meal_id': mealKey,
        'meal_name': write['meal_name'] ?? 'Meal',
        'tracking_state': 'logged',
        'adherence_status': write['adherence_status'],
        if (write['note'] case final String note when note.isNotEmpty)
          'note': note,
        if (write['photo_url'] case final String photo when photo.isNotEmpty)
          'photo_url': photo,
        'local_date': write['local_date'],
        'timezone': write['timezone'],
        'logged_at': previous?['logged_at'] ?? timestamp,
        'updated_at': timestamp,
      };
      records[mealKey] = record;
      return {
        'status': status,
        'already_recorded': existing,
        'tracking_state': 'logged',
        'adherence_status': record['adherence_status'],
        'record': record,
      };
    }
    expect(method, 'GET');
    final date = query?['date'] as String?;
    dates.add(date);
    if (!deferLoads) return _response(date ?? _mealToday);
    final result = Completer<Map<String, dynamic>>();
    requests.add(result);
    return result.future;
  }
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
    IntakeField.medications: 'None',
    IntakeField.diabetes: 'No',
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
  double? savedWeight;

  @override
  Future<IntakeFormWorkspace> load(String uid) async => IntakeFormWorkspace(
    answers: _answers,
    version: latest == null ? 0 : 1,
    draftRevision: latest == null ? 1 : 0,
    profileReady: true,
    latest: latest,
  );

  @override
  Future<IntakeFormWorkspace> saveDraft(
    String uid,
    IntakeFormChange change,
  ) async => IntakeFormWorkspace(
    answers: change.answers,
    version: change.version,
    draftRevision: change.draftRevision + 1,
    profileReady: true,
    latest: latest,
  );

  @override
  Future<IntakeFormWorkspace> submit(
    String uid,
    IntakeFormChange change,
    String requestId,
  ) {
    savedWeight = double.tryParse(change.answers[IntakeField.weight] ?? '');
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

ClientOnboardingJourney _journey({
  required bool submitted,
  bool published = false,
}) => ClientOnboardingJourney(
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
      state: published
          ? OnboardingStepState.completed
          : OnboardingStepState.notStarted,
    ),
    ClientOnboardingStep(
      key: 'plan',
      label: 'Diet Plan',
      state: published
          ? OnboardingStepState.completed
          : OnboardingStepState.locked,
    ),
  ],
  currentStepKey: published
      ? 'plan'
      : submitted
      ? 'consultation'
      : 'intake',
  completedCount: published
      ? 6
      : submitted
      ? 4
      : 3,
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
