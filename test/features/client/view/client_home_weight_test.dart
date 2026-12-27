import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:fitnep/model/client/client_engagement.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_record_weight_page.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/client/client_engagement.dart';
import 'package:fitnep/viewmodel/client/weight_history.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/empty_notifications.dart';
import '../../../support/fake_water_server.dart';
import '../../../support/offline_hosted_session.dart';
import '../../../support/weight_sources.dart';

const _client = 'client-1';
const _noSetup = ClientOnboardingProgress(
  status: ClientOnboardingStatus.completed,
);
const _bmi = Key('client_home_bmi_tile');
const _weight = Key('client_home_weight_tile');

/// The measurements Home reads, all of them changeable during a test.
class _Sources {
  List<MeasurementEntry> submitted = [];
  ClientOnboardingProgress setup = const ClientOnboardingProgress(
    status: ClientOnboardingStatus.completed,
    heightCm: 160,
    weightKg: 64,
  );
  Object? intakeError;
  Completer<void>? gate;
  final recorded = MemoryWeightRepository();
  final queue = MemoryWeightQueueStore();
}

class _NoPurchases extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Sources sources, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size size = const Size(400, 1600),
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
          uid: _client,
          role: FitNepRole.client,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchases()),
      authorizationRepositoryProvider.overrideWithValue(FakeWaterServer()),
      clientEngagementProvider.overrideWith(
        (ref, uid) async => ClientEngagement.fromJson(engagementJson()),
      ),
      clientMeasurementHistoryProvider.overrideWith((ref, uid) async {
        await sources.gate?.future;
        if (sources.intakeError case final error?) throw error;
        return sources.submitted;
      }),
      clientOnboardingProgressProvider.overrideWith(
        (ref, uid) async => sources.setup,
      ),
      weightRepositoryProvider.overrideWithValue(sources.recorded),
      weightQueueStoreProvider.overrideWithValue(sources.queue),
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
List<String> _texts(WidgetTester tester, Key tile) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: find.byKey(tile), matching: find.byType(Text)),
  ))
    text.data!,
];

Future<void> _recordWeight(WidgetTester tester, String kg) async {
  await tester.enterText(find.byType(TextField), kg);
  await tester.tap(find.text('Save weight'));
  await tester.pumpAndSettle();
}

void main() {
  final today = weightRecordDateId(DateTime.now());

  testWidgets(
    'Given setup measurements, when a weight is recorded, then Home and Progress show it at once',
    (tester) async {
      final sources = _Sources();
      final container = await _open(tester, sources);
      expect(_texts(tester, _weight), ['Weight', '64 kg', 'Height 160 cm']);
      expect(_texts(tester, _bmi).take(2), ['BMI', '25.0']);

      unawaited(
        container
            .read(appRouterProvider)
            .pushNamed(AppRoutes.clientRecordWeightName),
      );
      await tester.pumpAndSettle();
      await _recordWeight(tester, '60');
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(sources.recorded.records.keys, [today]);
      expect(sources.queue.entries, isEmpty);
      expect(_texts(tester, _weight), ['Weight', '60 kg', 'Height 160 cm']);
      expect(_texts(tester, _bmi).take(2), ['BMI', '23.4']);

      await tester.tap(find.byKey(_weight));
      await tester.pumpAndSettle();
      expect(find.byType(ClientWellnessPage), findsOneWidget);
      expect(find.text('23.4 kg/m²'), findsOneWidget);
    },
  );

  testWidgets(
    'Given no connection and no weight yet, when one is recorded from Home, then it is queued once and shown as pending',
    (tester) async {
      final sources = _Sources()
        ..setup = const ClientOnboardingProgress(
          status: ClientOnboardingStatus.completed,
          heightCm: 160,
        );
      final container = await _open(tester, sources);
      expect(_texts(tester, _weight), ['Weight', '—', 'Not recorded yet']);
      expect(_texts(tester, _bmi), ['BMI', '—', 'Not recorded yet']);
      container.read(connectionStatusProvider.notifier).reportFailure();
      await tester.tap(find.byKey(_weight));
      await tester.pumpAndSettle();
      expect(find.byType(ClientRecordWeightPage), findsOneWidget);
      await _recordWeight(tester, '64');

      expect(sources.queue.entries.single.record.weightKg, 64);
      expect(sources.recorded.records, isEmpty);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(_texts(tester, _weight), ['Weight', '64 kg', 'Pending sync']);
      expect(_texts(tester, _bmi).take(2), ['BMI', '25.0']);
    },
  );

  testWidgets(
    'Given a lost connection the app has not noticed yet, when a weight is saved, then it is queued and shown as pending',
    (tester) async {
      final sources = _Sources();
      final container = await _open(tester, sources);
      sources.recorded.error = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
      );
      unawaited(
        container
            .read(appRouterProvider)
            .pushNamed(AppRoutes.clientRecordWeightName),
      );
      await tester.pumpAndSettle();
      await _recordWeight(tester, '60');
      expect(sources.queue.entries.single.record.weightKg, 60);
      expect(find.byType(ClientHomePage), findsOneWidget);
    },
  );

  testWidgets(
    'Given a weight saved on another phone, when Home is pulled down, then the new weight and BMI show',
    (tester) async {
      final sources = _Sources();
      await _open(tester, sources);
      sources.recorded.records[today] = weightRecord(today, 60);
      await tester.fling(
        find.byKey(const Key('client_home_greeting')),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(_texts(tester, _weight)[1], '60 kg');
      expect(_texts(tester, _bmi)[1], '23.4');
    },
  );

  testWidgets(
    'Given slow or failing sources, when Home shows the tiles, then it says so and a tap loads them again',
    (tester) async {
      final sources = _Sources()
        ..gate = Completer<void>()
        ..setup = _noSetup
        ..intakeError = StateError('offline');
      final container = await _open(tester, sources);
      expect(_texts(tester, _weight), ['Weight', '—', 'Loading']);
      expect(_texts(tester, _bmi), ['BMI', '—', 'Loading']);

      sources.gate!.complete();
      await tester.pumpAndSettle();
      const failed = 'Could not load. Tap to try again.';
      expect(_texts(tester, _weight), ['Weight', '—', failed]);
      expect(_texts(tester, _bmi), ['BMI', '—', failed]);

      sources
        ..intakeError = null
        ..submitted = [
          MeasurementEntry(
            recordedAt: DateTime.utc(2026, 12),
            weightKg: 64,
            heightCm: 160,
          ),
        ];
      await tester.tap(find.byKey(_bmi));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(_texts(tester, _weight), ['Weight', '64 kg', 'Height 160 cm']);

      // Recorded weights cannot be read: the known weight may be an old one.
      sources.recorded.error = StateError('offline');
      container.invalidate(weightHistoryProvider(_client));
      await tester.pumpAndSettle();
      expect(_texts(tester, _weight), [
        'Weight',
        '64 kg',
        'May be out of date',
      ]);
      expect(_texts(tester, _bmi), ['BMI', '25.0', 'May be out of date']);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when the tiles cannot load, then the message fits',
      (tester) async {
        await _open(
          tester,
          _Sources()
            ..setup = _noSetup
            ..intakeError = StateError('offline'),
          mode: mode,
          textScale: 2,
          size: const Size(320, 2400),
        );
        await tester.scrollUntilVisible(
          find.byKey(_weight),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.takeException(), isNull);
        final caption = find.descendant(
          of: find.byKey(_weight),
          matching: find.text('Could not load. Tap to try again.'),
        );
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.descendant(of: caption, matching: find.byType(RichText)),
              )
              .didExceedMaxLines,
          isFalse,
        );
      },
    );
  }
}
