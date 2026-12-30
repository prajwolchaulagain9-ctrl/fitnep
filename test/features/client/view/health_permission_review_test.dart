import 'dart:async';

import 'package:fitnep/repo/client/health_connection_store.dart';
import 'package:fitnep/view/client/pages/client_health_data_page.dart';
import 'package:fitnep/view/client/pages/client_health_permission_explanation_page.dart';
import 'package:fitnep/view/client/pages/client_health_permission_request_page.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/widgets/client_health_data_section.dart';
import 'package:fitnep/view/client/widgets/client_health_overview.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/client_home_app.dart';
import '../../../support/fake_health_connect.dart';

const _homeReview = Key('client_home_review_health_permissions');
const _homeConnect = Key('client_home_connect_health_data');
const _homeRetry = Key('client_home_retry_health_data');
const _homeActivity = Key('client_home_view_daily_activity');
const _pageReview = Key('client_health_data_review_permissions');
const _pageConnect = Key('client_health_data_connect');
const _pageDisconnect = Key('client_health_data_disconnect');
const _ask = Key('client_health_permission_request_request');
const _nothingAdded = Key('client_health_permission_nothing_added');

/// Home, Health Data and the permission pages behind the real router, on a
/// phone that allows only some of the data.
void main() {
  late FakeHealthConnect phone;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    phone = FakeHealthConnect()
      ..steps[0] = 8150
      ..minutes[0] = 30
      ..distance[0] = 2500
      ..calories[0] = 210;
  });

  Future<ProviderContainer> openHome(
    WidgetTester tester,
    Set<String> granted, {
    bool connected = true,
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
    Size size = const Size(400, 4200),
  }) async {
    phone.granted = granted;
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

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  /// The client leaves the app and comes back.
  Future<void> leaveAndReturn(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  Finder inHomeCard(String text) => find.descendant(
    of: find.byType(ClientHealthDataSection),
    matching: find.text(text),
  );

  String row(WidgetTester tester, String permission) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byKey(Key('client_health_permission_$permission')),
          matching: find.byType(Text),
        ),
      )
      .last
      .data!;

  for (final (granted, missing) in <(Set<String>, String?)>[
    ({'steps', 'activity', 'distance', 'calories'}, null),
    ({'steps', 'activity'}, null),
    ({'steps'}, 'Activity is not allowed in Health Connect.'),
    (
      {'steps', 'distance', 'calories'},
      'Activity is not allowed in Health Connect.',
    ),
    ({'activity'}, 'Steps are not allowed in Health Connect.'),
    ({'activity', 'calories'}, 'Steps are not allowed in Health Connect.'),
    (
      {'distance', 'calories'},
      'Steps and activity are not allowed in Health Connect.',
    ),
  ]) {
    testWidgets(
      'Given only ${granted.join(', ')} allowed, when Home, Daily Activity and Health Data show, then all name the same missing data and keep every allowed reading',
      (tester) async {
        final steps = granted.contains('steps');
        await openHome(tester, granted);
        expect(tester.takeException(), isNull);
        expect(
          inHomeCard('8150 steps today'),
          steps ? findsOneWidget : findsNothing,
        );
        if (missing != null) expect(inHomeCard(missing), findsOneWidget);
        expect(inHomeCard('No steps recorded yet today.'), findsNothing);
        expect(find.byKey(_homeConnect), findsNothing);
        expect(
          find.byKey(_homeReview),
          missing == null ? findsNothing : findsOneWidget,
        );
        expect(tileTexts(tester, ClientHealthOverview.stepsKey).skip(1), [
          steps ? '8,150' : '—',
          steps
              ? 'Today, from Health Connect'
              : 'Steps are not allowed in Health Connect',
        ]);

        await tap(tester, _homeActivity);
        for (final (permission, value) in [
          ('steps', '8150'),
          ('activity', '30'),
          ('distance', '2.5 km'),
          ('calories', '210 kcal'),
        ]) {
          expect(
            find.text(value),
            granted.contains(permission) ? findsOneWidget : findsNothing,
            reason: permission,
          );
        }
        final refused = 4 - granted.length;
        expect(
          find.text('Not allowed in Health Connect'),
          refused == 0 ? findsNothing : findsNWidgets(refused),
        );
        await tester.pageBack();
        await tester.pumpAndSettle();

        unawaited(
          Navigator.of(tester.element(find.byType(ClientHomePage))).push(
            MaterialPageRoute<void>(
              builder: (_) => const ClientHealthDataPage(clientId: homeClient),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(missing == null ? 'Connected' : 'Partially Connected'),
          findsOneWidget,
        );
        if (missing != null) {
          expect(
            find.text('$missing FitNep still shows what you allowed.'),
            findsOneWidget,
          );
        }
        expect(find.byKey(_pageConnect), findsNothing);
        expect(find.byKey(_pageDisconnect), findsOneWidget);
        expect(
          find.byKey(_pageReview),
          refused == 0 ? findsNothing : findsOneWidget,
        );
        expect(find.text('0'), findsNothing);
        expect(find.textContaining('null'), findsNothing);
      },
    );
  }

  testWidgets(
    'Given steps allowed but none recorded, when Home shows, then it says that none were recorded, not that steps are missing',
    (tester) async {
      phone.steps.clear();
      await openHome(tester, {'steps'});
      expect(inHomeCard('No steps recorded yet today.'), findsOneWidget);
      expect(
        tileTexts(tester, ClientHealthOverview.stepsKey).last,
        'No steps recorded yet today',
      );
    },
  );

  testWidgets(
    'Given only activity allowed, when the client reviews from Home and allows the rest, then they are back on Home with their steps',
    (tester) async {
      await openHome(tester, {'activity'});
      await tap(tester, _homeReview);
      expect(find.byType(ClientHealthPermissionRequestPage), findsOneWidget);
      expect(phone.count('requestPermissions'), 0);
      expect(
        [
          for (final p in ['steps', 'activity', 'distance', 'calories'])
            row(tester, p),
        ],
        ['Not allowed', 'Allowed', 'Not allowed', 'Not allowed'],
      );
      await tap(tester, _ask);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(inHomeCard('8150 steps today'), findsOneWidget);
      expect(find.byKey(_homeReview), findsNothing);
    },
  );

  testWidgets(
    'Given Android no longer shows its screen, when the client reviews, then the page says so, offers settings, and follows what they allow there',
    (tester) async {
      await openHome(tester, {'steps'});
      await tap(tester, _homeReview);
      phone.willGrant = {};
      await tap(tester, _ask);
      expect(find.byType(ClientHealthPermissionRequestPage), findsOneWidget);
      expect(find.byKey(_nothingAdded), findsOneWidget);
      await tap(tester, const Key('client_health_permission_settings'));
      expect(phone.count('openSettings'), 1);

      phone.granted = {'steps', 'distance'};
      await leaveAndReturn(tester);
      expect(row(tester, 'distance'), 'Allowed');
      expect(find.byKey(_nothingAdded), findsNothing);
      phone.granted = {'steps', 'activity', 'distance', 'calories'};
      await leaveAndReturn(tester);
      expect(find.byKey(_ask), findsNothing);
      await tap(tester, const Key('client_health_permission_done'));
      expect(find.byType(ClientHomePage), findsOneWidget);
    },
  );

  testWidgets(
    'Given a review, when Health Connect fails, then the page stays, says so, and the allowed steps are still there',
    (tester) async {
      await openHome(tester, {'steps'});
      await tap(tester, _homeReview);
      phone.failure = PlatformException(code: 'failed');
      await tap(tester, _ask);
      expect(find.textContaining('did not answer'), findsOneWidget);
      expect(find.byType(ClientHealthPermissionRequestPage), findsOneWidget);
      phone.failure = null;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inHomeCard('8150 steps today'), findsOneWidget);
    },
  );

  testWidgets(
    'Given everything is revoked during a review, when the client returns, then the page asks as for a first connection',
    (tester) async {
      await openHome(tester, {'steps'});
      await tap(tester, _homeReview);
      phone.granted = {};
      await leaveAndReturn(tester);
      expect(find.text('Request Permission'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(_homeConnect), findsOneWidget);
      expect(inHomeCard('8150 steps today'), findsNothing);
    },
  );

  for (final (name, willGrant, title) in [
    ('some data', {'steps'}, 'Partially Connected'),
    ('all data', {'steps', 'activity'}, 'Connected'),
    ('nothing', <String>{}, 'Permission Denied'),
  ]) {
    testWidgets(
      'Given no connection, when the client connects from Home and allows $name, then they land on Health Data, not on the explanation again',
      (tester) async {
        phone.willGrant = willGrant;
        await openHome(tester, {}, connected: false);
        await tap(tester, _homeConnect);
        await tap(tester, _pageConnect);
        await tap(tester, const Key('client_health_permission_continue'));
        await tap(tester, _ask);
        expect(phone.count('requestPermissions'), 1);
        expect(
          find.byType(ClientHealthPermissionExplanationPage),
          findsNothing,
        );
        expect(find.text(title), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Given the status check fails, when the client tries again on Home, then the connection is back without asking Android',
    (tester) async {
      phone.failure = PlatformException(code: 'failed');
      await openHome(tester, {'steps', 'activity'});
      expect(inHomeCard('Could not check connection status.'), findsOneWidget);
      expect(find.byKey(_homeConnect), findsNothing);
      phone.failure = null;
      await tap(tester, _homeRetry);
      expect(inHomeCard('8150 steps today'), findsOneWidget);
      expect(phone.count('requestPermissions'), 0);
    },
  );

  testWidgets(
    'Given a partial connection, when the client disconnects on Health Data, then nothing is read and Home offers Connect again',
    (tester) async {
      final app = await openHome(tester, {'steps'});
      await app.read(clientHealthDataConnectedProvider.notifier).disconnect();
      await tester.pumpAndSettle();
      final reads = phone.count('readDays');
      await leaveAndReturn(tester);
      expect(phone.count('readDays'), reads);
      expect(find.byKey(_homeReview), findsNothing);
      expect(find.byKey(_homeConnect), findsOneWidget);
    },
  );

  for (final mode in ThemeMode.values.skip(1)) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when a partial client reviews, then Home and the review page fit and are readable',
      (tester) async {
        phone.willGrant = {};
        await openHome(
          tester,
          {'distance'},
          mode: mode,
          textScale: 2,
          size: const Size(320, 1400),
        );
        await tester.scrollUntilVisible(
          find.byKey(_homeReview),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tap(tester, _homeReview);
        await tester.scrollUntilVisible(
          find.byKey(_ask),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tap(tester, _ask);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      },
    );
  }
}
