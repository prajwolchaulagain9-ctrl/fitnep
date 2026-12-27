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

  group('Refreshing', () {
    const read = 'GET clients/client/water-intake';
    final provider = waterTrackerProvider('client');
    int reads(FakeWaterServer server) =>
        server.requests.where((request) => request == read).length;

    // The amounts are from today, as on a real phone.
    setUp(() => clock = DateTime.now());

    /// Loads the tracker the way another page would, and keeps it.
    Future<(ProviderContainer, WaterTracker)> loaded(
      FakeWaterServer server,
    ) async {
      final scope = container(server);
      scope.listen(provider, (_, _) {});
      await scope.read(provider.future);
      return (scope, scope.read(provider.notifier));
    }

    /// Water from another phone; the request list is left alone.
    Future<void> drinkElsewhere(FakeWaterServer server, String id) async {
      await server.answer('clients/client/water-intake', 'POST', {
        'amount_ml': 500,
        'request_id': 'another-phone-$id',
      });
      server.requests.removeLast();
    }

    test('Given a running refresh, when more are asked for, then they share its request and answer', () async {
      final server = FakeWaterServer();
      final (scope, tracker) = await loaded(server);
      await drinkElsewhere(server, 'a');
      server.gate = Completer();
      final answers = Future.wait([
        tracker.refresh(),
        tracker.refresh(),
        tracker.refreshIfStale(),
        tracker.refresh(),
      ]);
      server.gate!.complete();
      server.gate = null;
      expect(await answers, [true, true, true, true]);
      expect(reads(server), 2);
      expect(scope.read(provider).requireValue.today.totalMl, 500);

      // A failure is shared too, and the next call sends a new request.
      server
        ..nextError = FakeWaterServer.failure()
        ..gate = Completer();
      final failed = Future.wait([tracker.refresh(), tracker.refresh()]);
      server.gate!.complete();
      server.gate = null;
      expect(await failed, [false, false]);
      expect(reads(server), 3);
      expect(scope.read(provider).requireValue.outdated, isTrue);
      expect(await tracker.refresh(), isTrue);
      expect(reads(server), 4);
      expect(scope.read(provider).requireValue.outdated, isFalse);
    });

    test('Given the first load or its retry is running, when a refresh is asked for, then it waits for that answer', () async {
      final server = FakeWaterServer()..gate = Completer();
      final scope = container(server);
      scope.listen(provider, (_, _) {}, onError: (_, _) {});
      final tracker = scope.read(provider.notifier);
      final first = Future.wait([tracker.refresh(), tracker.refresh()]);
      server.nextError = FakeWaterServer.failure(503);
      server.gate!.complete();
      server.gate = null;
      expect(await first, [false, false]);
      expect(reads(server), 1);
      expect(scope.read(provider).hasError, isTrue);

      await tracker.refresh();
      await scope.read(provider.future);
      expect(reads(server), 2);
      scope.invalidate(provider);
      expect(await tracker.refresh(), isTrue);
      expect(reads(server), 3);
    });

    test('Given a refresh from before a change, when water is added or undone, then the older answer is dropped and not shared', () async {
      final server = FakeWaterServer();
      final (scope, tracker) = await loaded(server);
      // The read is answered with the day before the change.
      final late = Completer<void>();
      server.gate = late;
      final older = tracker.refresh();
      server.gate = null;
      await tracker.add(250);
      expect(reads(server), 2);
      await drinkElsewhere(server, 'b');
      final newer = tracker.refresh();
      expect(reads(server), 3, reason: 'an older read may miss the change');
      expect(await newer, isTrue);
      expect(scope.read(provider).requireValue.shownTotalMl, 750);
      late.complete();
      expect(await older, isTrue);
      expect(scope.read(provider).requireValue.shownTotalMl, 750);

      await tracker.undoLatest();
      expect(scope.read(provider).requireValue.shownTotalMl, 250);
      expect(reads(server), 3, reason: 'a saved change needs no read');
    });

    test('Given loaded amounts, when their age is checked, then only old, outdated or other-day ones are read again', () async {
      final server = FakeWaterServer();
      final (scope, tracker) = await loaded(server);
      await tracker.refreshIfStale();
      clock = clock.add(waterFreshFor - const Duration(seconds: 1));
      await tracker.refreshIfStale();
      expect(reads(server), 1);
      clock = clock.add(const Duration(seconds: 1));
      await tracker.refreshIfStale();
      expect(reads(server), 2);
      // A saved amount brings the server's totals with it.
      clock = clock.add(waterFreshFor);
      await tracker.add(250);
      await tracker.refreshIfStale();
      expect(reads(server), 2);

      server.nextError = FakeWaterServer.failure();
      await tracker.refresh();
      expect(await tracker.refreshIfStale(), isTrue);
      expect(reads(server), 4);
      server.date = FakeWaterServer.nepalDate(-1);
      await tracker.refresh();
      await tracker.refreshIfStale();
      expect(reads(server), 6);
      expect(scope.read(provider).requireValue.today.totalMl, 250);
    });

    /// A page that shows the total, with the tracker one tap away.
    Future<ProviderContainer> openHome(
      WidgetTester tester,
      FakeWaterServer server,
    ) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scope = container(server);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const ClientWaterIntakePage(clientId: 'client'),
                    ),
                  ),
                  child: Text(
                    'Home ${ref.watch(provider).value?.shownTotalMl}',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return scope;
    }

    testWidgets(
      'Given old amounts on another page, when the tracker opens, then they show at once and are updated with one request',
      (tester) async {
        final server = FakeWaterServer();
        await openHome(tester, server);
        await drinkElsewhere(server, 'c');
        clock = clock.add(waterFreshFor);
        server.gate = Completer();
        await tester.tap(find.byType(TextButton));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(total(tester), '0 ml');
        expect(find.text('Loading your water…'), findsNothing);
        server.gate!.complete();
        server.gate = null;
        await tester.pumpAndSettle();
        expect(total(tester), '500 ml');
        expect(reads(server), 2);

        // Back and in again right away: nothing is read.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Home 500'), findsOneWidget);
        await tester.tap(find.byType(TextButton));
        await tester.pumpAndSettle();
        expect(total(tester), '500 ml');
        expect(reads(server), 2);

        // Adding and undoing still works, and the other page follows.
        await tester.tap(quick(250));
        await tester.pumpAndSettle();
        expect(find.text('250 ml added'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Home 750'), findsOneWidget);
        expect(reads(server), 2);
      },
    );

    testWidgets(
      'Given no connection or lost access, when the tracker opens with old amounts, then it says so and can be tried again',
      (tester) async {
        final server = FakeWaterServer();
        await openHome(tester, server);
        clock = clock.add(waterFreshFor);
        server.nextError = FakeWaterServer.failure();
        await tester.tap(find.byType(TextButton));
        await tester.pumpAndSettle();
        expect(total(tester), '0 ml');
        expect(find.textContaining('Not updated.'), findsOneWidget);
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Not updated.'), findsNothing);
        expect(reads(server), 3);

        await tester.pageBack();
        await tester.pumpAndSettle();
        clock = clock.add(waterFreshFor);
        server.nextError = FakeWaterServer.failure(403);
        await tester.tap(find.byType(TextButton));
        await tester.pumpAndSettle();
        expect(find.byKey(ClientWaterIntakePage.totalKey), findsNothing);
        await tester.tap(find.byKey(const Key('fit_error_retry')));
        await tester.pumpAndSettle();
        expect(total(tester), '0 ml');
        expect(reads(server), 5);
      },
    );

    test('Given a first load, when the tracker closes before the answer, then nothing fails and it loads again later', () async {
      final server = FakeWaterServer();
      final gate = server.gate = Completer();
      final scope = container(server);
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final page = scope.listen(provider, (_, _) {});
        unawaited(scope.read(provider.notifier).refreshIfStale());
        page.close();
        await scope.pump();
        gate.complete();
        server.gate = null;
        await pumpEventQueue();
      }, (error, _) => errors.add(error));
      expect(errors, isEmpty);
      scope.listen(provider, (_, _) {});
      expect((await scope.read(provider.future)).today.totalMl, 0);
      expect(reads(server), 2);
    });

    testWidgets(
      'Given nothing loaded yet, when the tracker opens, then it loads once',
      (tester) async {
        final server = FakeWaterServer();
        await open(tester, server);
        expect(reads(server), 1);
        expect(find.byType(WaterWeekChart), findsOneWidget);
      },
    );
  });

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
