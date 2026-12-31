import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/client/screens/client_water_intake_page.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/client/providers/water_intake.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_water_server.dart';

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
  Finder quick(int amount) =>
      find.byKey(ClientWaterIntakePage.quickAddKey(amount));
  int adds(FakeWaterServer server) => server.requests
      .where((request) => request == 'POST clients/client/water-intake')
      .length;

  // The first request may already be saved. Sending the same one again lets the
  // server recognise it, so the water is not counted twice.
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
}
