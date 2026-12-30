import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fitnep/repo/authentication/hosted_session_service.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authentication/step_history_deletion_service.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/shared/backend_resolver.dart';
import 'package:fitnep/view/authentication/pages/registration_privacy_gate.dart';
import 'package:fitnep/view/client/pages/client_step_history_page.dart';
import 'package:fitnep/view/client/pages/step_history_deletion_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:fitnep/viewmodel/client/step_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/privacy_choices.dart';
import '../../support/step_history_server.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

/// Fails the test when a normal session is read or saved.
class _NoSessionStore implements HostedSessionStore {
  @override
  Future<String?> read(String key) => throw StateError('Session was read.');
  @override
  Future<void> write(String key, String? value) =>
      throw StateError('Session was written.');
}

class _SignOut extends AuthenticationController {
  static int count = 0;
  static bool succeeds = true;
  @override
  Future<bool> signOut() async {
    count++;
    return succeeds;
  }
}

const _delete = 'DELETE /clients/client/activity-days';
const _start = 'POST /sessions/step-history-deletion';

late StepHistoryServer normal;
late StepHistoryServer restricted;
late List<Map<String, Object>> privacyRequests;
HostedIdentity? actor;

Future<void> _open(
  WidgetTester tester, {
  bool declined = false,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = Size(320, textScale == 1 ? 1600 : 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(
          AuthorizationRepository(normal.client(), _Firestore()),
        ),
        privacyPreferencesRepositoryProvider.overrideWithValue(
          ActivitySharingChoice(),
        ),
        stepHistoryClockProvider.overrideWithValue(
          () => DateTime.utc(2026, 12, 29, 6),
        ),
        authenticationControllerProvider.overrideWith(_SignOut.new),
        registrationAcceptedProvider.overrideWith((_, _) async => false),
        registrationPrivacyProvider.overrideWithValue((data) async {
          privacyRequests.add(data);
          return true;
        }),
        backendResolverProvider.overrideWithValue(
          BackendResolver(candidates: ['https://api.test/']),
        ),
        hostedSessionServiceProvider.overrideWithValue(
          HostedSessionService(
            identity: () async => actor,
            store: _NoSessionStore(),
            enabled: true,
            dio: normal.client(),
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        routerConfig: GoRouter(
          initialLocation: AppRoutes.clientStepHistory,
          routes: [
            GoRoute(
              path: AppRoutes.clientStepHistory,
              builder: (_, _) {
                const page = ClientStepHistoryPage(clientId: 'client');
                return declined
                    ? const RegistrationPrivacyGate(uid: 'client', child: page)
                    : page;
              },
            ),
            GoRoute(
              path: AppRoutes.loginPath,
              builder: (_, _) => const Scaffold(body: Text('Login page')),
            ),
          ],
        ),
      ),
    ),
  );
  // The real provider, with only its network replaced.
  ProviderScope.containerOf(tester.element(find.byType(Router<Object>)))
          .read(stepHistoryDeletionServiceProvider)
          .dio
          .httpClientAdapter =
      restricted;
  await tester.pumpAndSettle();
  final button = find.byKey(
    declined ? deleteStepHistoryKey : ClientStepHistoryPage.deleteKey,
  );
  await tester.scrollUntilVisible(
    button,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

FilledButton _button(WidgetTester tester) =>
    tester.widget(find.byKey(StepHistoryDeletionPage.deleteKey));

Future<void> _tick(WidgetTester tester) async {
  await tester.tap(find.byKey(StepHistoryDeletionPage.understoodKey));
  await tester.pumpAndSettle();
}

Future<void> _tapDelete(WidgetTester tester) async {
  await tester.tap(find.byKey(StepHistoryDeletionPage.deleteKey));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    normal = StepHistoryServer()..steps['2026-12-28'] = 8150;
    restricted = StepHistoryServer()..steps['2026-12-28'] = 8150;
    privacyRequests = [];
    actor = (uid: 'client', token: 'token-1', authTime: 100);
    _SignOut.count = 0;
    _SignOut.succeeds = true;
  });
  const success = 'Your step history is deleted';

  group('From Step history', () {
    testWidgets(
      'Given saved days, when the client opens the page, then nothing is deleted before a tick and a separate tap, or when they keep it',
      (tester) async {
        await _open(tester);
        expect(find.textContaining('Every daily step total'), findsOneWidget);
        expect(find.textContaining('Your daily step goal, older'), findsOne);
        expect(_button(tester).onPressed, isNull);
        await tester.tap(find.byKey(StepHistoryDeletionPage.deleteKey));
        await _tick(tester);
        expect(_button(tester).onPressed, isNotNull);
        await _tick(tester);
        expect(_button(tester).onPressed, isNull);
        await tester.tap(find.text('Keep my step history'));
        await tester.pumpAndSettle();
        expect(find.text('8,150 steps'), findsOneWidget);
        expect(normal.log, isNot(contains(_delete)));
      },
    );

    testWidgets(
      'Given the server confirms, when the client deletes, then success shows, the days are gone and only the history route was used',
      (tester) async {
        await _open(tester);
        await _tick(tester);
        await _tapDelete(tester);
        expect(find.text(success), findsOneWidget);
        await tester.tap(find.byKey(StepHistoryDeletionPage.doneKey));
        await tester.pumpAndSettle();
        expect(find.text('8,150 steps'), findsNothing);
        expect(find.text('No steps saved for this week'), findsOneWidget);
        // The step goal and the old undated records have routes of their own.
        expect(normal.log.toSet(), {
          'GET /clients/client/activity-days',
          _delete,
        });
        expect(normal.log.where((line) => line == _delete), hasLength(1));
        expect(restricted.requests, isEmpty);
      },
    );

    testWidgets(
      'Given a busy server, when the client deletes and tries again, then success shows only after the confirmation',
      (tester) async {
        await _open(tester);
        await _tick(tester);
        normal.refuseDelete = (503, 'activity-busy');
        await _tapDelete(tester);
        expect(find.text('Not confirmed'), findsOneWidget);
        expect(find.text(success), findsNothing);
        await _tapDelete(tester);
        expect(find.text(success), findsOneWidget);
      },
    );

    testWidgets(
      'Given the answer is lost, when the client goes back, then the history shows what the server has now',
      (tester) async {
        await _open(tester);
        await _tick(tester);
        normal.lost.add('DELETE');
        await _tapDelete(tester);
        expect(find.textContaining('may still be there'), findsOneWidget);
        expect(find.text(success), findsNothing);
        await tester.tap(find.text('Keep my step history'));
        await tester.pumpAndSettle();
        expect(find.text('No steps saved for this week'), findsOneWidget);
      },
    );
  });

  group('Without the current privacy policy', () {
    testWidgets(
      'Given a client who does not accept, when they delete from the privacy step, then only the deletion-only session is used and nothing is accepted',
      (tester) async {
        await _open(tester, declined: true);
        expect(find.byType(StepHistoryDeletionPage), findsOneWidget);
        expect(restricted.requests, isEmpty, reason: 'nothing before the tick');
        await _tick(tester);
        await _tapDelete(tester);
        expect(find.text(success), findsOneWidget);
        expect(find.textContaining('have not accepted'), findsOneWidget);
        expect(restricted.log, [_start, _delete]);
        expect(
          restricted.requests.last.headers['X-FitNEP-Deletion-Session'],
          StepHistoryServer.sessionId,
        );
        // Neither the normal API client nor the normal session was used.
        expect(normal.requests, isEmpty);
        expect(privacyRequests, isEmpty);
        await tester.tap(find.byKey(StepHistoryDeletionPage.doneKey));
        await tester.pumpAndSettle();
        expect(find.text('Agree and continue'), findsOneWidget);
        expect(find.byType(ClientStepHistoryPage), findsNothing);
      },
    );

    for (final (name, status, code) in [
      ('an old sign-in', 401, 'recent-sign-in-required'),
      ('an ended session', 401, 'unauthenticated'),
    ]) {
      testWidgets(
        'Given $name, when they delete, then they are asked to sign in again and taken to log in',
        (tester) async {
          await _open(tester, declined: true);
          await _tick(tester);
          if (code == 'unauthenticated') {
            restricted.refuseDelete = (status, code);
          } else {
            restricted.refusals.add((status, code));
          }
          await _tapDelete(tester);
          expect(find.text('Sign in again first'), findsOneWidget);
          expect(find.text(success), findsNothing);
          expect(find.byKey(StepHistoryDeletionPage.deleteKey), findsNothing);
          final signIn = find.byKey(StepHistoryDeletionPage.signInKey);
          _SignOut.succeeds = false;
          await tester.tap(signIn);
          await tester.pumpAndSettle();
          expect(find.text('Login page'), findsNothing);
          _SignOut.succeeds = true;
          await tester.tap(signIn);
          await tester.pumpAndSettle();
          expect(find.text('Login page'), findsOneWidget);
          expect(find.byType(StepHistoryDeletionPage), findsNothing);
          expect(_SignOut.count, 2);
          expect(normal.requests, isEmpty);
        },
      );
    }

    testWidgets(
      'Given a lost answer, a busy server and a refusal, when they delete, then each is explained and a safe retry succeeds',
      (tester) async {
        await _open(tester, declined: true);
        await _tick(tester);
        restricted.lost.add('DELETE');
        await _tapDelete(tester);
        expect(find.text('Not confirmed'), findsOneWidget);
        restricted.refuseDelete = (503, 'activity-busy');
        await _tapDelete(tester);
        expect(find.text('Not confirmed'), findsOneWidget);
        restricted.refusals.add((403, 'permission-denied'));
        await _tapDelete(tester);
        expect(find.text('Not possible right now'), findsOneWidget);
        expect(find.text(success), findsNothing);
        await _tapDelete(tester);
        expect(find.text(success), findsOneWidget);
        expect(normal.requests, isEmpty);
      },
    );

    testWidgets(
      'Given another account is signed in by now, when they delete, then nothing is sent for anyone',
      (tester) async {
        await _open(tester, declined: true);
        await _tick(tester);
        actor = (uid: 'other', token: 'token-2', authTime: 100);
        await _tapDelete(tester);
        expect(find.text('Sign in again first'), findsOneWidget);
        expect(restricted.requests, isEmpty);
      },
    );
  });

  testWidgets(
    'Given a deletion is running, when back or the button is pressed again, then the page stays and one request is sent',
    (tester) async {
      await _open(tester, declined: true);
      await _tick(tester);
      final gate = restricted.gate = Completer<void>();
      await tester.tap(find.byKey(StepHistoryDeletionPage.deleteKey));
      await tester.pump();
      expect(_button(tester).onPressed, isNull);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(StepHistoryDeletionPage), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text(success), findsOneWidget);
      expect(restricted.log, [_start, _delete]);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final declined in [false, true]) {
      testWidgets(
        'Given a 320 px phone with 2x text in $mode (declined: $declined), when the page and a problem show, then they fit and stay readable',
        (tester) async {
          await _open(tester, declined: declined, mode: mode, textScale: 2);
          Future<void> show(Finder finder) async {
            await tester.ensureVisible(finder);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await expectLater(tester, meetsGuideline(textContrastGuideline));
          }

          await show(find.byKey(StepHistoryDeletionPage.understoodKey));
          await _tick(tester);
          await show(find.byKey(StepHistoryDeletionPage.deleteKey));
          (declined ? restricted : normal).refuseDelete = (401, 'x');
          await _tapDelete(tester);
          await show(find.byKey(StepHistoryDeletionPage.signInKey));
        },
      );
    }
  }
}
