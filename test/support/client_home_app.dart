import 'dart:async';

import 'package:fitnep/model/client/client_engagement.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/client/client_engagement.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'empty_notifications.dart';
import 'fake_water_server.dart';
import 'offline_hosted_session.dart';
import 'weight_sources.dart';

const homeClient = 'client-1';

/// The measurements Home reads, all of them changeable during a test.
class HomeSources {
  List<MeasurementEntry> submitted = [];
  ClientOnboardingProgress setup = const ClientOnboardingProgress(
    status: ClientOnboardingStatus.completed,
    heightCm: 160,
    weightKg: 64,
  );
  Object? intakeError;
  Completer<void>? gate;
  int submittedReads = 0;
  final water = FakeWaterServer();
  final recorded = MemoryWeightRepository();
  final queue = MemoryWeightQueueStore();
}

class _NoPurchases extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}

/// Opens the real client Home, router and pages included.
Future<ProviderContainer> openClientHome(
  WidgetTester tester,
  HomeSources sources, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size size = const Size(400, 1600),
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: homeClient,
          role: FitNepRole.client,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchases()),
      authorizationRepositoryProvider.overrideWithValue(sources.water),
      clientEngagementProvider.overrideWith(
        (ref, uid) async => ClientEngagement.fromJson(engagementJson()),
      ),
      clientMeasurementHistoryProvider.overrideWith((ref, uid) async {
        sources.submittedReads++;
        await sources.gate?.future;
        if (sources.intakeError case final error?) throw error;
        return sources.submitted;
      }),
      clientOnboardingProgressProvider.overrideWith(
        (ref, uid) async => sources.setup,
      ),
      weightRepositoryProvider.overrideWithValue(sources.recorded),
      weightQueueStoreProvider.overrideWithValue(sources.queue),
      ...overrides,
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
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// The texts on one tile: label, value and caption.
List<String> tileTexts(WidgetTester tester, Key tile) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: find.byKey(tile), matching: find.byType(Text)),
  ))
    text.data!,
];
