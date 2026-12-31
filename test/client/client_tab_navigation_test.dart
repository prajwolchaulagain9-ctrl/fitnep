import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/onboarding/client_onboarding_status.dart';
import 'package:fitnep/packages/models/package_purchase_entity.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/notifications/data/notification_repository.dart';
import 'package:fitnep/packages/data/package_purchase_repository.dart';
import 'package:fitnep/shared/screens/client_records_page.dart';
import 'package:fitnep/client/screens/client_home_page.dart';
import 'package:fitnep/support_chat/data/support_chat_repository.dart';
import 'package:fitnep/client/screens/client_support_chat_page.dart';
import 'package:fitnep/client/screens/client_wellness_page.dart';
import 'package:fitnep/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/client/screens/client_consultations_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/packages/providers/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_water_server.dart';
import '../support/offline_hosted_session.dart';
import '../support/support_chat_server.dart';
import '../support/weight_sources.dart';
import '../support/each_case.dart';

void main() {
  // The bar is the client's only main menu: each tab must open its own page and
  // be the one highlighted.
  testWidgets(
    "Given all four client tabs, when they open, then each page opens and the bar stays",
    (tester) async {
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
      expect(
        find.textContaining(RegExp(r'^👋 Good \w+, Tab$')),
        findsOneWidget,
      );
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
        ClientTab.supportChat: (
          AppRoutes.clientSupportChat,
          ClientSupportChatPage,
        ),
        ClientTab.consultations: (
          AppRoutes.clientConsultations,
          ClientConsultationsPage,
        ),
        ClientTab.home: (AppRoutes.clientHome, ClientHomePage),
      };
      expect(expectations.keys.toSet(), ClientTab.values.toSet());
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
    },
  );

  testWidgetsForEach(
    "Given the client dashboard in both modes at 320px and 2x text, when it opens, then it fits the screen",
    bothModes,
    (tester, mode) async {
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
      // The three account controls fit beside the title.
      expect(
        find.byKey(ClientHomePage.notificationButtonKey).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(ClientHomePage.profileButtonKey).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(ClientHomePage.signOutButtonKey).hitTestable(),
        findsOneWidget,
      );
      for (final key in [
        'client_home_bmi_tile',
        'client_home_weight_tile',
        'client_home_sleep_tile',
        'client_home_steps_tile',
        'client_quick_access_progress',
        'client_home_dietitians_link',
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          200,
          scrollable: list,
        );
        expect(tester.takeException(), isNull, reason: key);
      }
      // The dietitians are the end of the page. No Training card without a
      // working workout feature.
      for (final hidden in [
        'Training',
        'Messages',
        'Tasks',
        'Strength, mobility and movement',
      ]) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
    },
  );
}

ProviderContainer _container(_ClientApi api, {bool measured = true}) {
  return ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      clientOnboardingProgressProvider.overrideWith(
        (ref, uid) async => measured
            ? const ClientOnboardingProgress(
                status: ClientOnboardingStatus.completed,
                heightCm: 160,
                weightKg: 64,
              )
            : const ClientOnboardingProgress(
                status: ClientOnboardingStatus.completed,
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
      supportChatRepositoryProvider.overrideWithValue(
        FakeSupportChatServer().repository,
      ),
      packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchase()),
      weightRepositoryProvider.overrideWithValue(MemoryWeightRepository()),
      weightQueueStoreProvider.overrideWithValue(MemoryWeightQueueStore()),
    ],
  );
}

class _ClientApi extends Fake implements AuthorizationRepository {
  _ClientApi({FakeWaterServer? water})
    : weights = const [],
      consultations = const [],
      paid = true,
      _water = water ?? FakeWaterServer();

  final List<Map<String, dynamic>> consultations;
  final List<Map<String, dynamic>> weights;
  final FakeWaterServer _water;

  /// False: a registered client who has not paid for a package yet.
  final bool paid;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async => switch (path) {
    'clients/tab-client/water-intake' ||
    'clients/tab-client/water-intake/undo' ||
    'clients/tab-client/engagement' => await _water.answer(path, method, data),
    'consultations/me' => {'consultations': consultations},
    'onboarding/me' => {
      'onboarding': {
        'steps': [
          for (final (key, state) in [
            ('registration', 'completed'),
            ('package', paid ? 'completed' : 'in_progress'),
            ('payment', paid ? 'completed' : 'locked'),
            ('intake', paid ? 'in_progress' : 'locked'),
            ('consultation', 'locked'),
            ('plan', 'locked'),
          ])
            {'key': key, 'label': key, 'state': state},
        ],
        'current_step': paid ? 'intake' : 'package',
        'completed_count': paid ? 3 : 1,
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
  }) async => path == 'clients/tab-client/weight-history' ? weights : const [];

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
