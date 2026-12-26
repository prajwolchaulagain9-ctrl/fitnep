import 'dart:async';

import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/pages/client_water_intake_page.dart';
import 'package:fitnep/view/client/widgets/water_bottle.dart';
import 'package:fitnep/view/client/widgets/water_week_chart.dart';
import 'package:fitnep/view/shared/formats.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/water_intake.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_water_server.dart';

void main() {
  late DateTime clock;
  setUp(() => clock = DateTime(2026, 12, 26, 10));

  ProviderContainer container(FakeWaterServer server) {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(server),
        waterTapClockProvider.overrideWithValue(() => clock),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ProviderContainer> open(
    WidgetTester tester,
    FakeWaterServer server, {
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
    Size size = const Size(400, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scope = container(server);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const ClientWaterIntakePage(clientId: 'client'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return scope;
  }

  String total(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(ClientWaterIntakePage.totalKey)).data!;
  double bottle(WidgetTester tester) =>
      tester.widget<WaterBottle>(find.byType(WaterBottle)).progress;
  Finder quick(int amount) =>
      find.byKey(ClientWaterIntakePage.quickAddKey(amount));
  int adds(FakeWaterServer server) => server.requests
      .where((request) => request == 'POST clients/client/water-intake')
      .length;

  test(
    'Given amounts of water, when they are shown, then nothing is rounded',
    () {
      expect([0, 999, 1000, 2250, 1335].map(formatWater), [
        '0 ml',
        '999 ml',
        '1 L',
        '2.25 L',
        '1.335 L',
      ]);
    },
  );

  testWidgets(
    'Given a slow server, when a quick amount is tapped, then the total and bottle change at once and are confirmed later',
    (tester) async {
      final server = FakeWaterServer();
      await open(tester, server);
      expect((total(tester), bottle(tester)), ('0 ml', 0));

      server.gate = Completer();
      await tester.tap(quick(500));
      await tester.pump();
      expect((total(tester), bottle(tester)), ('500 ml', .25));
      expect(find.text('Saving…'), findsOneWidget);
      // A second tap while saving does nothing.
      await tester.tap(quick(500));
      await tester.tap(quick(250));
      server.gate!.complete();
      server.gate = null;
      await tester.pumpAndSettle();
      expect(total(tester), '500 ml');
      expect(find.text('500 ml added'), findsOneWidget);
      expect(adds(server), 1);
      // The app sends no date and no time.
      expect(server.bodies.single.keys, {'amount_ml', 'request_id'});
      expect(tester.takeException(), isNull);
    },
  );

  test('Given a fast server, when the same amount is tapped twice quickly, then one entry is saved, and a later tap adds another', () async {
    final server = FakeWaterServer();
    final scope = container(server);
    final provider = waterTrackerProvider('client');
    scope.listen(provider, (_, _) {});
    await scope.read(provider.future);
    final tracker = scope.read(provider.notifier);

    expect((await tracker.add(250)).result, WaterChangeResult.saved);
    clock = clock.add(const Duration(milliseconds: 200));
    expect((await tracker.add(250)).result, WaterChangeResult.ignored);
    // Another amount is another drink.
    expect((await tracker.add(330)).result, WaterChangeResult.saved);
    clock = clock.add(waterDoubleTapWindow);
    expect((await tracker.add(330)).result, WaterChangeResult.saved);
    expect(server.total, 910);
    expect(scope.read(provider).requireValue.shownTotalMl, 910);
    final ids = server.bodies.map((body) => body['request_id']).toSet();
    expect(ids, hasLength(3));
    expect(ids, everyElement(matches(RegExp(r'^[A-Za-z0-9_-]{16,128}$'))));
  });

  testWidgets(
    'Given a lost answer, when the client tries again, then the same request is sent and the water counts once',
    (tester) async {
      final server = FakeWaterServer()
        ..nextError = null
        ..failAfterSaving = true;
      await open(tester, server);
      server.nextError = FakeWaterServer.failure();
      await tester.tap(quick(250));
      await tester.pumpAndSettle();
      // Not confirmed, so not in the total, and no new amount can be added.
      expect(total(tester), '0 ml');
      expect(find.text('250 ml not saved'), findsOneWidget);
      expect(quick(250), findsNothing);
      expect(adds(server), 1);

      await tester.tap(find.byKey(ClientWaterIntakePage.retryKey));
      await tester.pumpAndSettle();
      expect(total(tester), '250 ml');
      expect(server.entries, hasLength(1));
      expect(
        server.bodies.map((body) => body['request_id']).toSet(),
        hasLength(1),
      );
      expect(quick(250), findsOneWidget);
    },
  );

  testWidgets(
    'Given an unsaved amount, when the client drops it, then the server decides whether it was saved',
    (tester) async {
      final server = FakeWaterServer()..failAfterSaving = true;
      await open(tester, server);
      server.nextError = FakeWaterServer.failure(503);
      await tester.tap(quick(330));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ClientWaterIntakePage.dropKey));
      await tester.pumpAndSettle();
      expect(total(tester), '330 ml');
      expect(find.text('330 ml not saved'), findsNothing);
    },
  );

  testWidgets(
    'Given a refused amount, when it is tapped, then the total goes back and the reason is shown',
    (tester) async {
      final server = FakeWaterServer();
      await open(tester, server);
      server.nextError = FakeWaterServer.failure(
        400,
        null,
        'You have reached the number of water entries for one day.',
      );
      await tester.tap(quick(250));
      await tester.pumpAndSettle();
      expect(total(tester), '0 ml');
      expect(find.textContaining('number of water entries'), findsOneWidget);
      expect(quick(250), findsOneWidget);
    },
  );

  testWidgets(
    'Given two entries, when the latest is undone, then only that one goes and the older one can be undone next',
    (tester) async {
      final server = FakeWaterServer()..yesterdayByNowMl = 500;
      await open(tester, server);
      expect(
        find.text('500 ml less than yesterday at this time'),
        findsOneWidget,
      );
      await tester.tap(quick(250));
      await tester.pumpAndSettle();
      await tester.tap(quick(500));
      await tester.pumpAndSettle();
      expect(
        find.text('250 ml more than yesterday at this time'),
        findsOneWidget,
      );
      expect(find.byKey(ClientWaterIntakePage.undoKey), findsOneWidget);

      await tester.tap(find.byKey(ClientWaterIntakePage.undoKey));
      await tester.pumpAndSettle();
      expect(total(tester), '250 ml');
      expect(find.text('Last entry undone'), findsOneWidget);
      expect(server.bodies.last, {'entry_id': 'entry-1'});
      await tester.tap(find.byKey(ClientWaterIntakePage.undoKey));
      await tester.pumpAndSettle();
      expect(total(tester), '0 ml');
      expect(find.byKey(ClientWaterIntakePage.undoKey), findsNothing);
      expect(find.text('No water added yet today.'), findsOneWidget);
    },
  );

  testWidgets(
    'Given water added on another phone, when this phone undoes or adds, then it shows the server’s day',
    (tester) async {
      final server = FakeWaterServer();
      await open(tester, server);
      await tester.tap(quick(250));
      await tester.pumpAndSettle();
      await server.answer('clients/client/water-intake', 'POST', {
        'amount_ml': 500,
        'request_id': 'another-phone-request',
      });
      await tester.tap(find.byKey(ClientWaterIntakePage.undoKey));
      await tester.pumpAndSettle();
      expect(total(tester), '750 ml');
      expect(find.text('Only the latest entry can be undone.'), findsOneWidget);
      await server.answer('clients/client/water-intake', 'POST', {
        'amount_ml': 1000,
        'request_id': 'another-phone-request-2',
      });
      await tester.tap(quick(330));
      await tester.pumpAndSettle();
      expect(total(tester), '2.08 L');
      expect(bottle(tester), greaterThan(1));
      expect(find.textContaining('target reached'), findsOneWidget);
    },
  );

  testWidgets(
    'Given a new Nepal day, when the app is opened again, then yesterday’s amount is gone',
    (tester) async {
      final server = FakeWaterServer();
      await open(tester, server);
      await tester.tap(quick(250));
      await tester.pumpAndSettle();
      server
        ..entries.clear()
        ..date = FakeWaterServer.nepalDate(1);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(total(tester), '0 ml');

      // Without a connection the last amounts stay, marked as not updated.
      server.nextError = FakeWaterServer.failure();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Not updated.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Not updated.'), findsNothing);
    },
  );

  testWidgets(
    'Given lost access or a failed load, when the tracker opens, then no amounts are shown and Try again works',
    (tester) async {
      final server = FakeWaterServer()
        ..nextError = FakeWaterServer.failure(403);
      await open(tester, server);
      expect(find.byKey(ClientWaterIntakePage.totalKey), findsNothing);
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(total(tester), '0 ml');
    },
  );

  testWidgets(
    'Given custom amounts, when one is not between 1 and 10,000, then it is refused in the sheet',
    (tester) async {
      final server = FakeWaterServer();
      await open(tester, server);
      await tester.tap(find.byKey(ClientWaterIntakePage.customKey));
      await tester.pumpAndSettle();
      for (final bad in ['', '0', '10001']) {
        await tester.enterText(find.byType(TextFormField), bad);
        await tester.tap(find.widgetWithText(FilledButton, 'Add'));
        await tester.pump();
        expect(
          find.text('Enter an amount between 1 and 10,000 ml.'),
          findsOneWidget,
        );
      }
      await tester.enterText(find.byType(TextFormField), '735');
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(total(tester), '735 ml');
      expect(adds(server), 1);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when the tracker is used, then everything fits and is labelled',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final server = FakeWaterServer(
          targetMl: 2600,
          targetSource: 'dietitian',
        )..nextTargetMl = 2800;
        await open(
          tester,
          server,
          mode: mode,
          textScale: 2,
          size: const Size(320, 3000),
        );
        expect(find.text('Target set by your dietitian'), findsOneWidget);
        expect(find.text('From tomorrow: 2.8 L'), findsOneWidget);
        await tester.tap(quick(330));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.bySemanticsLabel('Add 330 ml'), findsOneWidget);
        final yesterday = DateTime.parse(
          '${FakeWaterServer.nepalDate(-1)}T00:00:00Z',
        );
        expect(
          find.descendant(
            of: find.byType(WaterWeekChart),
            matching: find.bySemanticsLabel(
              '${formatDate(yesterday)}: 1.5 L of 2 L',
            ),
          ),
          findsOneWidget,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        semantics.dispose();
      },
    );
  }
}
