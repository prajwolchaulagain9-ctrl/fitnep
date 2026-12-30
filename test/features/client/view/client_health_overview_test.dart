import 'dart:async';
import 'dart:io';

import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/client/health_connection_store.dart';
import 'package:fitnep/view/client/pages/client_health_data_page.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_record_weight_page.dart';
import 'package:fitnep/view/client/pages/client_water_intake_page.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/client/widgets/client_engagement_sections.dart';
import 'package:fitnep/view/client/widgets/client_health_overview.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:fitnep/viewmodel/client/water_intake.dart';
import 'package:fitnep/viewmodel/client/weight_history.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/client_home_app.dart';
import '../../../support/fake_health_connect.dart';
import '../../../support/fake_water_server.dart';
import '../../../support/weight_sources.dart';
import '../../../support/each_case.dart';

const _bmi = ClientHealthOverview.bmiKey;
const _weight = ClientHealthOverview.weightKey;
const _water = ClientHealthOverview.waterKey;
const _sleep = ClientHealthOverview.sleepKey;
const _steps = ClientHealthOverview.stepsKey;
const _weekly = ClientHealthOverview.weeklyWeightKey;
const _failed = 'Could not load. Tap to try again.';

final _now = DateTime.now().toUtc();
DateTime _ago(int days) => _now.subtract(Duration(days: days));
String _date(int days) => weightRecordDateId(_ago(days));

void _record(HomeSources sources, Map<int, double> weights) {
  for (final MapEntry(key: days, value: kg) in weights.entries) {
    sources.recorded.records[_date(days)] = weightRecord(_date(days), kg);
  }
}

void _drink(HomeSources sources, int amountMl) => sources.water.entries.add({
  'id': 'saved-${sources.water.entries.length}',
  'amount_ml': amountMl,
  'recorded_at': _now.toIso8601String(),
});

int _waterReads(HomeSources sources) => sources.water.requests
    .where((request) => request == 'GET clients/$homeClient/water-intake')
    .length;

Future<void> _scrollToTop(WidgetTester tester) async {
  tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .jumpTo(0);
  await tester.pumpAndSettle();
}

Future<void> _pullDown(WidgetTester tester) async {
  await _scrollToTop(tester);
  await tester.fling(
    find.byKey(const Key('client_home_greeting')),
    const Offset(0, 400),
    1000,
  );
  await tester.pumpAndSettle();
}

/// Turns the stack to [page], counted from 1.
Future<void> _toPage(WidgetTester tester, int page) async {
  await _scrollToTop(tester);
  final previous = find.byKey(FitSmartStack.previousKey);
  for (var i = 0; i < 2; i++) {
    await tester.tap(previous);
    await tester.pumpAndSettle();
  }
  for (var i = 1; i < page; i++) {
    await tester.tap(find.byKey(FitSmartStack.nextKey));
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Key tile) async {
  await tester.tap(find.byKey(tile).hitTestable());
  await tester.pumpAndSettle();
}

Map<String, double> _charted(WidgetTester tester, Finder chart) => {
  for (final point in tester.widget<TrendLineChart>(chart).points)
    point.date!.toIso8601String().substring(0, 10): point.value,
};
final _cardChart = find.descendant(
  of: find.byKey(_weekly),
  matching: find.byType(TrendLineChart),
);

void main() {
  // The real font: the test font is much wider than the text people see.
  setUpAll(() async {
    final font = File('lib/view/assets/fonts/Inter-Variable.ttf');
    await (FontLoader(
      'Inter',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
  });

  testWidgets(
    'Given Home, when the overview shows, then its six cards are in order, two on each page, below the greeting',
    (tester) async {
      await openClientHome(tester, HomeSources());
      final stack = tester.widget<FitSmartStack>(find.byType(FitSmartStack));
      expect(stack.cards.map((card) => card.label), [
        'BMI',
        'Current Weight',
        'Water Intake',
        'Sleep Tracking',
        'Steps Counter',
        'Weekly Weight Progress',
      ]);
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final order = [
        top(find.byKey(const Key('client_home_greeting'))),
        top(find.text('Health overview')),
        top(find.byKey(_bmi)),
        top(find.text('Achievement badges')),
        top(find.text('Today’s goals')),
        top(find.text('Daily streak')),
      ];
      expect(order, [...order]..sort());

      const pages = [
        [_bmi, _weight],
        [_water, _sleep],
        [_steps, _weekly],
      ];
      for (final (index, keys) in pages.indexed) {
        await _toPage(tester, index + 1);
        for (final key in pages.expand((page) => page)) {
          expect(
            find.byKey(key).hitTestable(),
            keys.contains(key) ? findsOneWidget : findsNothing,
            reason: 'page ${index + 1}: $key',
          );
        }
        // Side by side on a normal phone.
        final [first, second] = keys;
        expect(top(find.byKey(first)), top(find.byKey(second)));
      }
    },
  );

  testWidgets(
    'Given Home, when it shows, then all six cards are equally tall',
    (tester) async {
      final sources = HomeSources();
      _record(sources, {0: 63, 2: 64});
      _drink(sources, 1200);
      await openClientHome(tester, sources);
      // The chart card is the tallest one.
      expect(_cardChart, findsOneWidget);
      expect({
        for (final key in [_bmi, _weight, _water, _sleep, _steps, _weekly])
          tester.getSize(find.byKey(key, skipOffstage: false)).height,
      }, hasLength(1));
      expect([
        for (final tile in tester.widgetList<StatTile>(
          find.byType(StatTile, skipOffstage: false),
        ))
          tile.compact,
      ], List.filled(6, true));
    },
  );

  testWidgetsForEach(
    'Given any screen size, when Home shows with and without records, then all six card surfaces have the same height',
    [
      ('phone', const Size(400, 1600), 1.0, true),
      ('360 px phone', const Size(360, 1600), 1.0, true),
      ('narrow phone', const Size(320, 1600), 1.0, false),
      ('phone, large text', const Size(400, 2600), 2.0, false),
      ('tablet', const Size(800, 1600), 1.0, true),
      ('tablet, large text', const Size(800, 2600), 2.0, true),
    ],
    (tester, screen) async {
      final (layout, size, textScale, sideBySide) = screen;
      for (final (recorded, mode) in [
        (true, ThemeMode.light),
        (false, ThemeMode.light),
        (true, ThemeMode.dark),
      ]) {
        final reason = 'recorded: $recorded, $mode';
        final sources = HomeSources();
        if (recorded) {
          _record(sources, {0: 63, 2: 64});
          _drink(sources, 1200);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await openClientHome(
          tester,
          sources,
          mode: mode,
          size: size,
          textScale: textScale,
        );
        final surfaces = [
          for (final key in [_bmi, _weight, _water, _sleep, _steps, _weekly])
            tester.getRect(
              find
                  .descendant(
                    of: find.byKey(key, skipOffstage: false),
                    matching: find.byType(Material, skipOffstage: false),
                    skipOffstage: false,
                  )
                  .first,
            ),
        ];
        expect(
          {for (final surface in surfaces) surface.height},
          hasLength(1),
          reason: reason,
        );
        expect(surfaces[0].top == surfaces[1].top, sideBySide, reason: reason);
        for (final surface in surfaces.take(2)) {
          expect(surface.right, lessThanOrEqualTo(size.width), reason: reason);
        }
        expect(
          Theme.of(tester.element(find.byKey(_bmi))).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );
        expect(tester.takeException(), isNull, reason: reason);
      }
    },
    name: (screen) =>
        '${screen.$1} (${screen.$2.width.round()} px, text ${screen.$3})',
  );

  testWidgets(
    'Given each card, when it is tapped, then it opens its page or explains itself',
    (tester) async {
      final sources = HomeSources();
      _record(sources, {0: 63, 2: 64});
      await openClientHome(tester, sources);
      for (final (page, tile, destination) in [
        (1, _bmi, ClientWellnessPage),
        (1, _weight, ClientWellnessPage),
        (2, _water, ClientWaterIntakePage),
        (3, _weekly, ClientWellnessPage),
      ]) {
        await _toPage(tester, page);
        await _tap(tester, tile);
        expect(find.byType(destination), findsOneWidget, reason: '$tile');
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(ClientHomePage), findsOneWidget);
        // Home is where it was left.
        expect(find.byKey(tile).hitTestable(), findsOneWidget);
      }
      expect(tileTexts(tester, _sleep), [
        'Sleep Tracking',
        '—',
        'Not connected',
      ]);
      await _toPage(tester, 2);
      await _tap(tester, _sleep);
      final dialog = find.byType(AlertDialog);
      for (final text in ['Sleep Tracking', 'no sleep times are shown']) {
        expect(
          find.descendant(of: dialog, matching: find.textContaining(text)),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    },
  );

  testWidgets(
    'Given no measurements, when the cards show, then they say so and Current Weight opens Record weight',
    (tester) async {
      final sources = HomeSources()
        ..setup = const ClientOnboardingProgress(
          status: ClientOnboardingStatus.completed,
        );
      await openClientHome(tester, sources);
      const missing = ['—', 'Not recorded yet'];
      expect(tileTexts(tester, _bmi), ['BMI', ...missing]);
      expect(tileTexts(tester, _weight), ['Current Weight', ...missing]);
      expect(tileTexts(tester, _weekly), [
        'Weekly Weight Progress',
        '—',
        'Record weight on two different days to see a trend',
      ]);
      expect(_cardChart, findsNothing);
      await _tap(tester, _weight);
      expect(find.byType(ClientRecordWeightPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, _bmi);
      expect(find.byType(ClientWellnessPage), findsOneWidget);
    },
  );

  group('Steps Counter', () {
    late FakeHealthConnect phone;
    void connectPhone() {
      FlutterSecureStorage.setMockInitialValues({});
      phone = FakeHealthConnect()..granted = {'steps', 'activity'};
    }

    setUp(connectPhone);

    Future<ProviderContainer> openHome(
      WidgetTester tester, {
      bool connected = true,
      ThemeMode mode = ThemeMode.light,
      double textScale = 1,
      Size size = const Size(400, 1600),
    }) async {
      if (connected) {
        await HealthConnectionStore().setConnected(homeClient, connected: true);
      }
      return openClientHome(
        tester,
        HomeSources(),
        mode: mode,
        textScale: textScale,
        size: size,
        overrides: [healthDataOwnerProvider.overrideWithValue(homeClient)],
      );
    }

    for (final (name, steps, value, caption) in [
      ('8,150 steps', 8150, '8,150', 'Today, from Health Connect'),
      ('a recorded zero', 0, '0', 'Today, from Health Connect'),
      ('no steps', null, '—', 'No steps recorded yet today'),
    ]) {
      testWidgets(
        'Given a connected phone with $name today, when Home shows, then the card says so, reads once and opens Health Data',
        (tester) async {
          // Yesterday's steps are never shown as today's.
          phone.steps[1] = 4321;
          if (steps != null) phone.steps[0] = steps;
          await openHome(tester);
          expect(tileTexts(tester, _steps), ['Steps Counter', value, caption]);
          expect(phone.count('readDays'), 1);
          await _toPage(tester, 3);
          await _tap(tester, _steps);
          expect(find.byType(ClientHealthDataPage), findsOneWidget);
        },
      );
    }

    testWidgets(
      'Given only activity is allowed, when Home shows, then the card points to the permission instead of 0 steps',
      (tester) async {
        phone
          ..granted = {'activity'}
          ..steps[0] = 8150
          ..minutes[0] = 30;
        await openHome(tester);
        expect(tileTexts(tester, _steps), [
          'Steps Counter',
          '—',
          'Steps are not allowed in Health Connect',
        ]);
      },
    );

    testWidgets(
      'Given steps on the card, when a later reading fails, then the old steps go and it says so',
      (tester) async {
        phone.steps[0] = 8150;
        await openHome(tester);
        phone.readFailure = PlatformException(code: 'failed');
        await _pullDown(tester);
        expect(tileTexts(tester, _steps), [
          'Steps Counter',
          '—',
          'Could not read your steps',
        ]);
      },
    );

    for (final disconnect in [true, false]) {
      testWidgets(
        'Given steps on the card, when the client ${disconnect ? 'disconnects' : 'removes the permission'}, then no frame shows them without a connection',
        (tester) async {
          phone.steps[0] = 8150;
          final app = await openHome(tester);
          expect(tileTexts(tester, _steps)[1], '8,150');
          final connection = app.read(
            clientHealthDataConnectedProvider.notifier,
          );
          if (disconnect) {
            unawaited(connection.disconnect());
          } else {
            phone.granted = {};
            unawaited(connection.refreshStatus());
          }
          for (var frame = 0; frame < 20; frame++) {
            // What the frame about to be drawn knows.
            final known = app.read(clientHealthDataConnectedProvider);
            await tester.pump();
            if (known.isConnected) continue;
            expect(tileTexts(tester, _steps), [
              'Steps Counter',
              '—',
              'Not connected',
            ], reason: 'frame $frame');
          }
          expect(
            app.read(clientHealthDataConnectedProvider),
            HealthConnectStatus.notRequested,
          );
          await _toPage(tester, 3);
          await _tap(tester, _steps);
          expect(find.byType(AlertDialog), findsOneWidget);
        },
      );
    }

    testWidgets(
      'Given a slow first reading, when Home shows, then the card says Loading and not 0, and then the steps',
      (tester) async {
        phone
          ..steps[0] = 8150
          ..gate = Completer<void>();
        await openHome(tester);
        expect(tileTexts(tester, _steps), ['Steps Counter', '—', 'Loading']);
        phone.gate!.complete();
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _steps)[1], '8,150');
      },
    );

    testWidgets(
      'Given the client refuses the permission, when Home shows, then the card says so and explains it',
      (tester) async {
        phone
          ..granted = {}
          ..willGrant = {};
        final app = await openHome(tester, connected: false);
        await app.read(clientHealthDataConnectedProvider.notifier).connect();
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _steps), [
          'Steps Counter',
          '—',
          'Permission not given',
        ]);
        await _toPage(tester, 3);
        await _tap(tester, _steps);
        expect(find.byType(AlertDialog), findsOneWidget);
      },
    );

    for (final (name, prepare, caption) in <(String, VoidCallback, String)>[
      ('no connection', () {}, 'Not connected'),
      (
        'no Health Connect app',
        () => phone.availability = 'install',
        'Health Connect needed',
      ),
      (
        'an unsupported phone',
        () => phone.availability = 'unavailable',
        'Not available on this phone',
      ),
    ]) {
      testWidgets(
        'Given $name, when the card is tapped, then it explains what is needed, reads nothing and offers Health Data',
        (tester) async {
          prepare();
          phone.steps[0] = 8150;
          await openHome(tester, connected: false);
          expect(tileTexts(tester, _steps), ['Steps Counter', '—', caption]);
          await _toPage(tester, 3);
          await _tap(tester, _steps);
          final dialog = find.byType(AlertDialog);
          for (final text in [
            'Health Connect on Android',
            'Android 9 or newer',
            'your permission, and Connect pressed',
            'only while you use FitNep',
            'iPhones are not supported',
          ]) {
            expect(
              find.descendant(of: dialog, matching: find.textContaining(text)),
              findsOneWidget,
              reason: text,
            );
          }
          expect(find.textContaining('cannot count steps'), findsNothing);
          expect(phone.calls, isNot(contains('readDays')));
          expect(phone.calls, isNot(contains('requestPermissions')));
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          expect(find.byType(ClientHomePage), findsOneWidget);
          await _tap(tester, _steps);
          await tester.tap(find.text('Open Health Data'));
          await tester.pumpAndSettle();
          expect(find.byType(ClientHealthDataPage), findsOneWidget);
        },
      );
    }

    testWidgetsForEach(
      'Given a small phone or large text in both modes, when the longest caption shows, then it is not cut off',
      [
        for (final mode in bothModes)
          for (final (size, textScale) in [
            (const Size(320, 1600), 1.0),
            (const Size(400, 2600), 2.0),
          ])
            (mode, size, textScale),
      ],
      (tester, screen) async {
        final (mode, size, textScale) = screen;
        phone.granted = {'activity'};
        await openHome(tester, mode: mode, size: size, textScale: textScale);
        await _toPage(tester, 3);
        expect(tester.takeException(), isNull);
        for (final text in tester.renderObjectList<RenderParagraph>(
          find.descendant(
            of: find.byKey(_steps),
            matching: find.byType(RichText),
          ),
        )) {
          expect(
            text.didExceedMaxLines,
            isFalse,
            reason: text.text.toPlainText(),
          );
        }
      },
      name: (screen) =>
          '${screen.$2.width.round()} px, text ${screen.$3}, ${screen.$1.name} mode',
      setUp: connectPhone,
    );
  });

  group('Water Intake', () {
    double? bar(WidgetTester tester) => tester
        .widgetList<LinearProgressIndicator>(
          find.descendant(
            of: find.byKey(_water),
            matching: find.byType(LinearProgressIndicator),
          ),
        )
        .firstOrNull
        ?.value;

    for (final (amount, target, value, caption, progress) in [
      (0, 2000, '0 ml', 'Nothing logged yet today. Target: 2 L', 0.0),
      (1200, 2000, '1.2 L', '60% of 2 L', .6),
      // Never rounded up to a target that is not reached.
      (2999, 3000, '2.999 L', '99% of 3 L', .99),
      (2500, 2000, '2.5 L', '100%, 2 L target reached', 1.0),
    ]) {
      testWidgets(
        'Given $amount ml of $target ml, when Home shows, then the amount, target and percentage are right',
        (tester) async {
          final sources = HomeSources()..water.targetMl = target;
          if (amount > 0) _drink(sources, amount);
          await openClientHome(tester, sources);
          expect(tileTexts(tester, _water), ['Water Intake', value, caption]);
          expect(bar(tester), progress);
        },
      );
    }

    testWidgets(
      'Given slow, failed and lost connections, when Home shows, then no amount is invented and the other cards stay',
      (tester) async {
        final sources = HomeSources()..water.gate = Completer<void>();
        _drink(sources, 500);
        final container = await openClientHome(tester, sources);
        expect(tileTexts(tester, _water), ['Water Intake', '—', 'Loading']);
        expect(bar(tester), isNull);

        sources.water.gate!.complete();
        sources.water.gate = null;
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _water)[1], '500 ml');

        // Offline: the last amount stays, marked as possibly old.
        final tracker = container.read(
          waterTrackerProvider(homeClient).notifier,
        );
        sources.water.nextError = FakeWaterServer.failure();
        await tracker.refresh();
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _water).skip(1), [
          '500 ml',
          '25% of 2 L. May be out of date',
        ]);

        // Lost access: the amount is gone, and only this card has failed.
        sources.water.nextError = FakeWaterServer.failure(403);
        await tracker.refresh();
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _water).skip(1), ['—', _failed]);
        expect(bar(tester), isNull);
        expect(tileTexts(tester, _weight)[1], '64 kg');
        await _toPage(tester, 2);
        await _tap(tester, _water);
        expect(find.byType(ClientHomePage), findsOneWidget);
        expect(tileTexts(tester, _water)[1], '500 ml');
      },
    );

    testWidgets(
      'Given an addition without an answer, when Home shows, then it is not counted and the card says so',
      (tester) async {
        final sources = HomeSources();
        final container = await openClientHome(tester, sources);
        sources.water.nextError = FakeWaterServer.failure();
        await container
            .read(waterTrackerProvider(homeClient).notifier)
            .add(250);
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _water).skip(1), [
          '0 ml',
          'Nothing logged yet today. Target: 2 L. One amount is not saved yet',
        ]);
      },
    );

    testWidgets(
      'Given water today, when Home and the tracker show it, then overview, goal and tracker agree from one read',
      (tester) async {
        final sources = HomeSources()..water.targetMl = 2500;
        _drink(sources, 1200);
        final container = await openClientHome(tester, sources);
        const goal = ClientEngagementSections.waterGoalKey;
        Finder goalText(String text) =>
            find.descendant(of: find.byKey(goal), matching: find.text(text));
        expect(tileTexts(tester, _water)[1], '1.2 L');
        await tester.scrollUntilVisible(
          find.byKey(goal),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(goalText('1.2 L of 2.5 L (default target)'), findsOneWidget);
        await tester.ensureVisible(find.byKey(goal));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(goal));
        await tester.pumpAndSettle();
        expect(find.byType(ClientWaterIntakePage), findsOneWidget);
        expect(find.textContaining('1.2 L'), findsWidgets);
        expect(_waterReads(sources), 1);

        await container
            .read(waterTrackerProvider(homeClient).notifier)
            .add(300);
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(goalText('1.5 L of 2.5 L (default target)'), findsOneWidget);
        await _scrollToTop(tester);
        expect(tileTexts(tester, _water)[1], '1.5 L');
        expect(_waterReads(sources), 1);
      },
    );

    testWidgets(
      'Given Home and the tracker, when they open, resume and refresh, then water is read once each time',
      (tester) async {
        final sources = HomeSources();
        await openClientHome(tester, sources, size: const Size(400, 700));
        expect(_waterReads(sources), 1);
        expect(sources.submittedReads, 1);
        expect(sources.recorded.historyReads, 1);

        // Far down Home and back: the cards are not loaded again, and the
        // stack is still on the same page.
        await _toPage(tester, 2);
        final list = find.byType(Scrollable).first;
        await tester.fling(list, const Offset(0, -4000), 4000);
        await tester.pumpAndSettle();
        expect(find.byKey(_water).hitTestable(), findsNothing);
        await tester.scrollUntilVisible(
          find.byKey(_water).hitTestable(),
          -300,
          scrollable: list,
        );
        expect(_waterReads(sources), 1);
        expect(sources.recorded.historyReads, 1);

        // The tracker opens with what Home just loaded.
        await _tap(tester, _water);
        expect(find.byType(ClientWaterIntakePage), findsOneWidget);
        expect(_waterReads(sources), 1);
        void resume() => tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        // Home and the tracker both refresh and share one request.
        resume();
        await tester.pumpAndSettle();
        expect(_waterReads(sources), 2);
        await tester.tap(find.byKey(ClientWaterIntakePage.quickAddKey(500)));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(tileTexts(tester, _water).skip(1), ['500 ml', '25% of 2 L']);
        expect(_waterReads(sources), 2);

        await _pullDown(tester);
        expect(_waterReads(sources), 3);
        expect(sources.submittedReads, 2);
        expect(sources.recorded.historyReads, 2);
      },
    );
  });

  group('Weekly Weight Progress', () {
    /// Opens Progress from the card: its chart, period and latest weight.
    Future<(Map<String, double>, String, String)> progress(
      WidgetTester tester,
    ) async {
      await _toPage(tester, 3);
      await _tap(tester, _weekly);
      final chart = find.byKey(const Key('client_wellness_weight_chart'));
      await tester.scrollUntilVisible(
        chart,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final chosen = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((chip) => chip.selected)
          .map((chip) => (chip.label as Text).data!)
          .first;
      return (
        _charted(tester, chart),
        chosen,
        tester
            .widget<Text>(find.byKey(ClientWellnessPage.latestWeightKey))
            .data!,
      );
    }

    testWidgets(
      'Given submitted, recorded and queued weights, when the card shows, then it has the points and period of Progress',
      (tester) async {
        final sources = HomeSources()
          ..submitted = [
            MeasurementEntry(recordedAt: _ago(5), weightKg: 66, heightCm: 160),
          ];
        _record(sources, {20: 70, 2: 64});
        sources.queue.entries = MemoryWeightQueueStore([
          weightRecord(_date(0), 63.5),
        ]).entries;
        await openClientHome(tester, sources);
        expect(tileTexts(tester, _weekly).take(3), [
          'Weekly Weight Progress',
          '↓ 2.5 kg',
          'Last 7 days. Pending sync',
        ]);
        final points = _charted(tester, _cardChart);
        expect(points, {_date(5): 66, _date(2): 64, _date(0): 63.5});
        final weight = tileTexts(tester, _weight)[1];
        final (charted, period, latest) = await progress(tester);
        expect(charted, points);
        expect((period, latest), ('7 days', weight));
      },
    );

    testWidgets(
      'Given one weight a week, when the card shows, then it names 30 days, as Progress does',
      (tester) async {
        final sources = HomeSources();
        _record(sources, {1: 64, 8: 63, 15: 62.5, 45: 70});
        await openClientHome(tester, sources);
        expect(tileTexts(tester, _weekly).skip(1).take(2), [
          '↑ 1.5 kg',
          'Last 30 days',
        ]);
        final points = _charted(tester, _cardChart);
        expect(points.values, [62.5, 63, 64]);
        final (charted, period, latest) = await progress(tester);
        expect(charted, points);
        expect((period, latest), ('30 days', '64 kg'));
      },
    );

    testWidgets(
      'Given equal weights and then failing sources, when the card shows, then it never hides that weights are missing',
      (tester) async {
        final sources = HomeSources()
          ..submitted = [
            MeasurementEntry(recordedAt: _ago(6), weightKg: 65),
            MeasurementEntry(recordedAt: _ago(3), weightKg: 65),
          ];
        final container = await openClientHome(tester, sources);
        expect(tileTexts(tester, _weekly).skip(1).take(2), [
          '0 kg',
          'Last 7 days',
        ]);

        sources.recorded.error = StateError('offline');
        container.invalidate(weightHistoryProvider(homeClient));
        await tester.pumpAndSettle();
        expect(
          tileTexts(tester, _weekly)[2],
          'Last 7 days. Some weights are missing',
        );
        expect(_cardChart, findsOneWidget);
        expect(tileTexts(tester, _water)[2], startsWith('Nothing logged yet'));

        // Nothing can be read: a tap tries again and stays on Home.
        sources.intakeError = StateError('offline');
        await _pullDown(tester);
        expect(tileTexts(tester, _weekly).skip(1), ['—', _failed]);
        sources
          ..intakeError = null
          ..recorded.error = null;
        await _toPage(tester, 3);
        await _tap(tester, _weekly);
        expect(find.byType(ClientHomePage), findsOneWidget);
        expect(tileTexts(tester, _weekly)[2], 'Last 7 days');
      },
    );
  });

  for (final longest in [true, false]) {
    testWidgetsForEach(
      'Given a 320 px phone with 2x text in both modes, when the cards ${longest ? 'warn' : 'have figures'}, then every page fits, one card below the other',
      bothModes,
      (tester, mode) async {
        final sources = HomeSources();
        _drink(sources, 1200);
        _record(sources, {8: 64, 9: 65});
        sources.queue.entries = MemoryWeightQueueStore([
          weightRecord(_date(0), 63.5),
        ]).entries;
        if (longest) sources.intakeError = StateError('offline');
        final container = await openClientHome(
          tester,
          sources,
          mode: mode,
          textScale: 2,
          size: const Size(320, 1400),
        );
        if (longest) {
          final tracker = container.read(
            waterTrackerProvider(homeClient).notifier,
          );
          sources.water.nextError = FakeWaterServer.failure();
          await tracker.add(250);
          sources.water.nextError = FakeWaterServer.failure();
          await tracker.refresh();
          await tester.pumpAndSettle();
        }
        expect(_cardChart, findsOneWidget);
        for (final (index, (first, second)) in const [
          (_bmi, _weight),
          (_water, _sleep),
          (_steps, _weekly),
        ].indexed) {
          await _toPage(tester, index + 1);
          expect(tester.takeException(), isNull);
          final upper = tester.getRect(find.byKey(first));
          final lower = tester.getRect(find.byKey(second));
          expect(lower.top, greaterThan(upper.bottom));
          for (final rect in [upper, lower]) {
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(320));
          }
          for (final key in [first, second]) {
            expect(
              Theme.of(tester.element(find.byKey(key))).brightness,
              mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
            );
            for (final text in tester.renderObjectList<RenderParagraph>(
              find.descendant(
                of: find.byKey(key),
                matching: find.byType(RichText),
              ),
            )) {
              expect(
                text.didExceedMaxLines,
                isFalse,
                reason: text.text.toPlainText(),
              );
            }
          }
        }
      },
    );
  }
}
