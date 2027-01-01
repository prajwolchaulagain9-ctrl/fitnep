import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fitnep/authentication/data/hosted_session_service.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/authentication/data/step_history_deletion_service.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/shared/data/backend_resolver.dart';
import 'package:fitnep/authentication/screens/registration_privacy_gate.dart';
import 'package:fitnep/client/screens/client_step_history_page.dart';
import 'package:fitnep/client/screens/step_history_deletion_page.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/authentication/providers/privacy_preferences_controller.dart';
import 'package:fitnep/client/providers/step_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/privacy_choices.dart';
import '../support/step_history_server.dart';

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
  static bool succeeds = true;
  @override
  Future<bool> signOut() async => succeeds;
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
    _SignOut.succeeds = true;
  });
  const success = 'Your step history is deleted';

  group('Without the current privacy policy', () {
    // Refusing the privacy policy must not take away the right to delete one's
    // data, and deleting must not count as accepting.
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
  });
}
