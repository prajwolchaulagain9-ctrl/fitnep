import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/consultations/pages/client_consultations_page.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/offline_hosted_session.dart';

void main() {
  testWidgets('all five client tabs open their pages and keep the bar', (
    tester,
  ) async {
    final container = _container(_ClientApi());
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
    expect(find.byType(ClientHomePage), findsOneWidget);
    expect(find.text('Hello, Tab'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.byKey(const Key('client_home_bmi_tile')), findsOneWidget);
    expect(find.text('25.0'), findsOneWidget);
    expect(find.text('64 kg'), findsOneWidget);

    await tester.tap(find.byKey(const Key('client_home_bmi_tile')));
    await tester.pumpAndSettle();
    expect(find.byType(ClientWellnessPage), findsOneWidget);
    expect(find.byType(ClientBottomNavigation), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ClientHomePage), findsOneWidget);

    final expectations = <ClientTab, (String, Type)>{
      ClientTab.plan: (AppRoutes.clientRecords, ClientRecordsPage),
      ClientTab.consultations: (
        AppRoutes.clientConsultations,
        ClientConsultationsPage,
      ),
      ClientTab.notifications: (
        AppRoutes.clientNotifications,
        NotificationsPage,
      ),
      ClientTab.profile: (AppRoutes.ownProfile, ProfilePage),
      ClientTab.home: (AppRoutes.clientHome, ClientHomePage),
    };
    for (final MapEntry(key: tab, value: (path, page))
        in expectations.entries) {
      await tester.tap(find.byKey(ValueKey('client_tab_${tab.name}')));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, path);
      expect(find.byType(page), findsOneWidget, reason: tab.label);
      final bar = tester.widget<ClientBottomNavigation>(
        find.byType(ClientBottomNavigation),
      );
      expect(bar.current, tab);
      expect(tester.takeException(), isNull);
    }
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('dashboard fits at 320px with 2x text ($mode)', (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final list = find.byType(Scrollable).first;
      for (final key in [
        'client_home_bmi_tile',
        'client_home_weight_tile',
        'client_home_dietitians_link',
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          200,
          scrollable: list,
        );
        expect(tester.takeException(), isNull, reason: key);
      }
      await tester.scrollUntilVisible(
        find.text('Payments'),
        200,
        scrollable: list,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('consultations tab lists upcoming and past without booking', (
    tester,
  ) async {
    final api = _ClientApi(
      consultations: [
        _consultation('past', DateTime.utc(2024, 1, 5, 4), 'completed'),
        _consultation('next', DateTime.utc(2099, 1, 5, 4), 'scheduled'),
      ],
    );
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
        child: const MaterialApp(
          home: ClientConsultationsPage(clientId: 'tab-client'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Upcoming'), findsWidgets);
    expect(find.text('Past consultations'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Payment verified'), findsOneWidget);
    expect(find.textContaining('Schedule'), findsNothing);
    expect(find.textContaining('Book'), findsNothing);
  });
}

ProviderContainer _container(_ClientApi api) {
  return ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      clientOnboardingProgressProvider.overrideWith(
        (ref, uid) async => const ClientOnboardingProgress(
          status: ClientOnboardingStatus.completed,
          heightCm: 160,
          weightKg: 64,
        ),
      ),
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'tab-client',
          role: FitNepRole.client,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(_NoNotifications()),
      packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchase()),
    ],
  );
}

Map<String, dynamic> _consultation(String id, DateTime at, String status) => {
  'id': id,
  'client_id': 'tab-client',
  'scheduled_at': at.toIso8601String(),
  'duration_minutes': 30,
  'mode': 'video',
  'status': status,
  'dietitian_name': 'Synthetic Dietitian',
};

class _ClientApi extends Fake implements AuthorizationRepository {
  _ClientApi({this.consultations = const []});

  final List<Map<String, dynamic>> consultations;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async => switch (path) {
    'consultations/me' => {'consultations': consultations},
    'onboarding/me' => {
      'onboarding': {
        'steps': [
          for (final (key, state) in [
            ('registration', 'completed'),
            ('package', 'completed'),
            ('payment', 'completed'),
            ('intake', 'in_progress'),
            ('consultation', 'locked'),
            ('plan', 'locked'),
          ])
            {'key': key, 'label': key, 'state': state},
        ],
        'current_step': 'intake',
        'completed_count': 3,
        'total': 6,
      },
    },
    'profile/me' => {
      'account': {
        'id': 'tab-client',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'full_name': 'Tab Client',
        'email': 'tab@example.test',
        'date_of_birth': '1990-01-01',
      },
    },
    _ => <String, dynamic>{},
  };

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => const [];

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async =>
      (rows: const <Map<String, dynamic>>[], sessionId: null);
}

class _NoNotifications extends Fake implements NotificationRepository {
  @override
  Future<List<NotificationEntity>> getNotifications() async => const [];
}

class _NoPurchase extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}
