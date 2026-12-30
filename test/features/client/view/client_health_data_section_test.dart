import 'dart:async';

import 'package:fitnep/repo/client/health_connection_store.dart';
import 'package:fitnep/view/client/widgets/client_health_data_section.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/client_home_app.dart';
import '../../../support/fake_health_connect.dart';

const _notConnected =
    'Connect your phone to track steps and activity alongside your meals and '
    'water.';

void main() {
  late FakeHealthConnect phone;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    phone = FakeHealthConnect()..granted = {'steps', 'activity'};
  });

  Future<ProviderContainer> openHome(
    WidgetTester tester, {
    bool connected = true,
  }) async {
    if (connected) {
      await HealthConnectionStore().setConnected(homeClient, connected: true);
    }
    return openClientHome(
      tester,
      HomeSources(),
      overrides: [healthDataOwnerProvider.overrideWithValue(homeClient)],
    );
  }

  /// What the card says under its title.
  List<String> card(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(ClientHealthDataSection),
        matching: find.byType(Text),
      ),
    ))
      if (!const [
        'Health Data',
        'Connect',
        'View Daily Activity',
        'Review permissions',
        'Try again',
        'View Health Data',
      ].contains(text.data))
        text.data!,
  ];

  for (final (name, steps, texts) in [
    ('8150 steps', 8150, ['8150 steps today', 'HEALTH CONNECT']),
    ('a recorded zero', 0, ['0 steps today', 'HEALTH CONNECT']),
    ('no steps', null, ['No steps recorded yet today.']),
  ]) {
    testWidgets(
      'Given a connected phone with $name today, when Home shows, then the Health Data card says so',
      (tester) async {
        phone.steps[1] = 4321;
        if (steps != null) phone.steps[0] = steps;
        await openHome(tester);
        expect(card(tester), texts);
      },
    );
  }

  testWidgets(
    'Given a slow reading that then fails, when Home shows, then the card says Loading and then that it failed, never that nothing was recorded',
    (tester) async {
      phone
        ..steps[0] = 8150
        ..gate = Completer<void>();
      await openHome(tester);
      expect(card(tester), ['Loading…']);
      phone.gate!.completeError(PlatformException(code: 'failed'));
      await tester.pumpAndSettle();
      expect(card(tester), ['Could not read your steps. Pull down to retry.']);
    },
  );

  testWidgets(
    'Given steps on the card, when a later reading fails, then the old steps go',
    (tester) async {
      phone.steps[0] = 8150;
      final app = await openHome(tester);
      phone.readFailure = PlatformException(code: 'failed');
      app.invalidate(healthDataRecordsProvider);
      await tester.pumpAndSettle();
      expect(card(tester), ['Could not read your steps. Pull down to retry.']);
    },
  );

  for (final disconnect in [true, false]) {
    testWidgets(
      'Given steps on the card, when the client ${disconnect ? 'disconnects' : 'removes the permission'}, then no frame shows them without a connection',
      (tester) async {
        phone.steps[0] = 8150;
        final app = await openHome(tester);
        final connection = app.read(clientHealthDataConnectedProvider.notifier);
        if (disconnect) {
          unawaited(connection.disconnect());
        } else {
          phone.granted = {};
          unawaited(connection.refreshStatus());
        }
        for (var frame = 0; frame < 20; frame++) {
          final known = app.read(clientHealthDataConnectedProvider);
          await tester.pump();
          if (known.isConnected) continue;
          expect(card(tester), [_notConnected], reason: 'frame $frame');
        }
        expect(card(tester), [_notConnected]);
      },
    );
  }

  testWidgets(
    'Given only the step permission is removed, when it is checked, then the old steps go at once and the card points to the permission',
    (tester) async {
      phone.steps[0] = 8150;
      final app = await openHome(tester);
      phone
        ..granted = {'activity'}
        ..gate = Completer<void>();
      await app
          .read(clientHealthDataConnectedProvider.notifier)
          .refreshStatus();
      await tester.pump();
      expect(card(tester), ['Steps are not allowed in Health Connect.']);
      phone.gate!.complete();
      await tester.pumpAndSettle();
      expect(card(tester), ['Steps are not allowed in Health Connect.']);
    },
  );

  testWidgets(
    'Given no connection, when Home shows, then the card asks to connect and reads nothing',
    (tester) async {
      phone.steps[0] = 8150;
      await openHome(tester, connected: false);
      expect(card(tester), [_notConnected]);
      expect(phone.calls, isNot(contains('readDays')));
    },
  );
}
