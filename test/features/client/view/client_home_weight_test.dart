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
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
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

  group('Progress', () {
    final now = DateTime.now().toUtc();
    DateTime ago(int days) => now.subtract(Duration(days: days));
    String date(int days) => weightRecordDateId(ago(days));
    MeasurementEntry submitted(int days, double kg) =>
        MeasurementEntry(recordedAt: ago(days), weightKg: kg, heightCm: 160);
    final chart = find.byKey(const Key('client_wellness_weight_chart'));

    /// Opens Progress from the weight tile, checks that it has the BMI of
    /// Home and scrolls to the chart card.
    Future<void> openProgress(WidgetTester tester) async {
      final bmi = _texts(tester, _bmi)[1];
      await tester.ensureVisible(find.byKey(_weight));
      await tester.tap(find.byKey(_weight));
      await tester.pumpAndSettle();
      expect(find.text('$bmi kg/m²'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('7 days'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    Map<String, double> charted(WidgetTester tester) => {
      for (final point in tester.widget<TrendLineChart>(chart).points)
        point.date!.toIso8601String().substring(0, 10): point.value,
    };
    String latest(WidgetTester tester) => tester
        .widget<Text>(find.byKey(ClientWellnessPage.latestWeightKey))
        .data!;
    bool selected(String label) => find
        .byWidgetPredicate(
          (widget) =>
              widget is ChoiceChip &&
              widget.selected &&
              (widget.label as Text).data == label,
        )
        .evaluate()
        .isNotEmpty;

    testWidgets(
      'Given submitted, recorded and queued weights, when Progress opens, then the chart has them all and agrees with Home',
      (tester) async {
        final sources = _Sources()
          ..submitted = [submitted(40, 70), submitted(5, 66), submitted(3, 65)];
        // Recorded on the same day as a submitted one, which it replaces.
        sources.recorded.records[date(3)] = weightRecord(date(3), 64.5);
        sources.recorded.records[date(2)] = weightRecord(date(2), 64);
        sources.queue.entries = MemoryWeightQueueStore([
          weightRecord(date(0), 63),
        ]).entries;
        await _open(tester, sources);
        expect(_texts(tester, _weight), ['Weight', '63 kg', 'Pending sync']);
        await openProgress(tester);
        expect(charted(tester), {
          date(5): 66,
          date(3): 64.5,
          date(2): 64,
          date(0): 63,
        });
        expect(latest(tester), '63 kg');
        expect(selected('7 days'), isTrue);
        expect(find.text('↓ 7 kg since first record'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('client_wellness_weight_history')),
            matching: find.text('Pending sync'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Showing 30 days'), findsNothing);
        expect(find.text('Some weights are missing'), findsNothing);
        await tester.tap(find.text('All time'));
        await tester.pumpAndSettle();
        expect(charted(tester).keys, contains(date(40)));
      },
    );

    testWidgets(
      'Given one weight a week, when Progress opens, then it shows 30 days, says why, and keeps a period the client picks',
      (tester) async {
        final sources = _Sources();
        for (final (days, kg) in [(1, 62.0), (8, 63.0), (15, 64.0)]) {
          sources.recorded.records[date(days)] = weightRecord(date(days), kg);
        }
        await _open(tester, sources);
        await openProgress(tester);
        const note =
            'Showing 30 days: the last 7 days have fewer than two weights.';
        expect(selected('30 days'), isTrue);
        expect(find.text(note), findsOneWidget);
        expect(charted(tester).values, [64, 63, 62]);
        expect(latest(tester), '62 kg');

        await tester.tap(find.text('7 days'));
        await tester.pumpAndSettle();
        expect(selected('7 days'), isTrue);
        expect(find.text(note), findsNothing);
        expect(chart, findsNothing);
        await tester.tap(find.text('30 days'));
        await tester.pumpAndSettle();
        expect(chart, findsOneWidget);
        expect(find.text(note), findsNothing);
      },
    );

    testWidgets(
      'Given a single recorded weight, when Progress opens, then it asks for more weights and shows no chart',
      (tester) async {
        final sources = _Sources();
        sources.recorded.records[today] = weightRecord(today, 62);
        await _open(tester, sources);
        await openProgress(tester);
        expect(selected('7 days'), isTrue);
        expect(chart, findsNothing);
        expect(
          find.text('Add at least two weights to see a trend.'),
          findsOneWidget,
        );
        expect(latest(tester), '62 kg');
        expect(find.textContaining('since first record'), findsNothing);
      },
    );

    testWidgets(
      'Given one source fails, when Progress opens, then the rest shows with a warning until a retry works',
      (tester) async {
        final sources = _Sources()
          ..submitted = [submitted(6, 66), submitted(4, 65)]
          ..intakeError = StateError('offline');
        sources.recorded.records[date(2)] = weightRecord(date(2), 64);
        sources.recorded.records[date(1)] = weightRecord(date(1), 63);
        final container = await _open(tester, sources);
        expect(_texts(tester, _weight)[1], '63 kg');
        expect(_texts(tester, _weight)[2], 'May be out of date');
        await openProgress(tester);
        const missing = 'Some weights are missing';
        expect(find.text(missing), findsOneWidget);
        expect(charted(tester).values, [64, 63]);
        expect(latest(tester), '63 kg');
        expect(find.textContaining('since first record'), findsNothing);

        sources.intakeError = null;
        final retry = find.descendant(
          of: find.byKey(const Key('client_wellness_weight_history')),
          matching: find.text('Try again'),
        );
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text(missing), findsNothing);
        expect(charted(tester).values, [66, 65, 64, 63]);
        expect(find.text('↓ 3 kg since first record'), findsOneWidget);

        // Now the recorded ones fail: Home falls back in the same way.
        sources.recorded.error = StateError('offline');
        container.invalidate(weightHistoryProvider(_client));
        await tester.pumpAndSettle();
        expect(find.text(missing), findsOneWidget);
        expect(charted(tester).values, [66, 65]);
        expect(latest(tester), '65 kg');
        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();
        expect(_texts(tester, _weight), [
          'Weight',
          '65 kg',
          'May be out of date',
        ]);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given a 320 px phone with 2x text in $mode, when Progress warns and shows 30 days, then everything fits',
        (tester) async {
          final sources = _Sources()..intakeError = StateError('offline');
          for (final (days, kg) in [(1, 62.0), (8, 63.0)]) {
            sources.recorded.records[date(days)] = weightRecord(date(days), kg);
          }
          await _open(
            tester,
            sources,
            mode: mode,
            textScale: 2,
            size: const Size(320, 2400),
          );
          await openProgress(tester);
          expect(find.text('Some weights are missing'), findsOneWidget);
          expect(find.textContaining('Showing 30 days'), findsOneWidget);
          expect(chart, findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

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
