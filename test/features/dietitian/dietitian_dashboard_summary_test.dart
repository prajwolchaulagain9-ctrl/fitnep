import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/dietitians/dietitian_dashboard_summary.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/dietitian/dietitian_dashboard_repository.dart';
import 'package:fitnep/repo/shared/friendly_error.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_dashboard_summary_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records every request and answers the summary route with [responses]
/// in turn (an [Exception] entry is thrown instead).
class _SummaryApi extends Fake implements AuthorizationRepository {
  _SummaryApi(this.responses);

  final List<Object> responses;
  final requests = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    requests.add('$method $path');
    final next = responses.length > 1 ? responses.removeAt(0) : responses.first;
    if (next is Exception) throw next;
    return Map<String, dynamic>.from(next as Map);
  }
}

/// Holds every summary request open until the test completes it, in the
/// order the requests were sent.
class _PendingApi extends Fake implements AuthorizationRepository {
  final pending = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) {
    expect('$method $path', 'GET dietitian/dashboard-summary');
    final response = Completer<Map<String, dynamic>>();
    pending.add(response);
    return response.future;
  }
}

FitNepAccount _account(String id, String role) => FitNepAccount.fromJson({
  'id': id,
  'role': role,
  'account_status': 'active',
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
  'full_name': 'Fictional Person',
  'email': '$id@example.test',
});

const _counts = {
  'assigned_clients': 12,
  'plans_awaiting_review': 3,
  'plans_to_prepare': 4,
  'plans_returned': 2,
};

ProviderContainer _container(
  AuthorizationRepository api,
  Stream<FitNepAccount?> session,
) {
  final container = ProviderContainer(
    overrides: [
      authorizationRepositoryProvider.overrideWithValue(api),
      accountSessionProvider.overrideWith((ref) => session),
    ],
  );
  addTearDown(container.dispose);
  // Home watches the summary; Riverpod pauses providers nobody listens to.
  final subscription = container.listen(
    dietitianDashboardSummaryProvider,
    (_, _) {},
  );
  addTearDown(subscription.close);
  return container;
}

void main() {
  group('DietitianDashboardSummary.fromJson', () {
    test("Given a dietitian summary response, when it is parsed, then the counts are read and other fields are ignored", () {
      final summary = DietitianDashboardSummary.fromJson({
        ..._counts,
        'unexpected': 'ignored',
      });
      expect(summary.assignedClients, 12);
      expect(summary.plansAwaitingReview, 3);
      expect(summary.plansToPrepare, 4);
      expect(summary.plansReturned, 2);
      // An older server does not send this one: unknown, not zero.
      expect(summary.intakesToReview, isNull);
      expect(
        DietitianDashboardSummary.fromJson({..._counts, 'intakes_to_review': 0})
            .intakesToReview,
        0,
      );
      expect(
        DietitianDashboardSummary.fromJson({
          'assigned_clients': 0,
          'plans_awaiting_review': 0,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        }),
        const DietitianDashboardSummary(
          assignedClients: 0,
          plansAwaitingReview: 0,
          plansToPrepare: 0,
          plansReturned: 0,
        ),
      );
    });

    test("Given missing, invalid, or negative summary counts, when the response is parsed, then it is rejected", () {
      final invalid = <Object?>[
        null,
        'not a map',
        const <String, dynamic>{},
        {'assigned_clients': 1},
        // A response from before the task counts existed.
        {'assigned_clients': 1, 'plans_awaiting_review': 1},
        {..._counts, 'plans_to_prepare': null},
        {..._counts, 'intakes_to_review': null},
        {..._counts, 'intakes_to_review': -1},
        {..._counts, 'plans_to_prepare': -1},
        {..._counts, 'plans_returned': '2'},
        {..._counts, 'plans_returned': 1.5},
        {..._counts}..remove('plans_returned'),
        {
          'plans_awaiting_review': 1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        {
          'assigned_clients': null,
          'plans_awaiting_review': 1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        {
          'assigned_clients': '4',
          'plans_awaiting_review': 1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        {
          'assigned_clients': 4.5,
          'plans_awaiting_review': 1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        {
          'assigned_clients': 4,
          'plans_awaiting_review': -1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        {
          'assigned_clients': true,
          'plans_awaiting_review': 1,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
      ];
      for (final json in invalid) {
        expect(
          () => DietitianDashboardSummary.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });

    test("Given a malformed summary response, when the page shows it, then a generic message is shown", () {
      Object? error;
      try {
        DietitianDashboardSummary.fromJson({'assigned_clients': 'x'});
      } catch (caught) {
        error = caught;
      }
      expect(
        friendlyErrorMessage(error, action: 'load your dashboard'),
        'FitNep could not load your dashboard. Please try again.',
      );
    });
  });

  group('DietitianDashboardRepository', () {
    test("Given the summary route, when it loads, then it sends one GET through the API client", () async {
      final api = _SummaryApi([_counts]);
      final summary = await DefaultDietitianDashboardRepository(api).summary();
      expect(api.requests, ['GET dietitian/dashboard-summary']);
      expect(
        summary,
        const DietitianDashboardSummary(
          assignedClients: 12,
          plansAwaitingReview: 3,
          plansToPrepare: 4,
          plansReturned: 2,
        ),
      );
    });

    test("Given a summary request fails, when the failure returns, then it passes to the caller unchanged", () async {
      final failure = Exception('offline');
      final api = _SummaryApi([failure]);
      await expectLater(
        DefaultDietitianDashboardRepository(api).summary(),
        throwsA(same(failure)),
      );
    });
  });

  group('dietitianDashboardSummaryProvider', () {
    test("Given a dietitian, when the summary loads, then it loads once and shares the result", () async {
      final api = _SummaryApi([_counts]);
      final container = _container(
        api,
        Stream.value(_account('dietitian-1', 'dietitian')),
      );
      expect(container.read(dietitianDashboardSummaryProvider).isLoading, true);
      final summary = await container.read(
        dietitianDashboardSummaryProvider.future,
      );
      expect(summary?.assignedClients, 12);
      expect(summary?.plansAwaitingReview, 3);
      // Reading again (another Home visit) does not send another request.
      await container.read(dietitianDashboardSummaryProvider.future);
      expect(container.read(dietitianDashboardSummaryProvider).value, summary);
      expect(api.requests, ['GET dietitian/dashboard-summary']);
    });

    test("Given another role or a signed-out person, when the summary loads, then the request is never sent", () async {
      for (final account in <FitNepAccount?>[
        null,
        _account('client-1', 'client'),
        _account('staff-1', 'staff'),
        _account('admin-1', 'admin'),
      ]) {
        final api = _SummaryApi([_counts]);
        final container = _container(api, Stream.value(account));
        expect(
          await container.read(dietitianDashboardSummaryProvider.future),
          isNull,
          reason: account?.role.name ?? 'signed out',
        );
        expect(api.requests, isEmpty, reason: account?.role.name);
      }
    });

    test("Given the summary load fails, when the error state shows, then it is not retried", () async {
      final api = _SummaryApi([Exception('offline')]);
      final container = _container(
        api,
        Stream.value(_account('dietitian-1', 'dietitian')),
      );
      await expectLater(
        container.read(dietitianDashboardSummaryProvider.future),
        throwsException,
      );
      expect(container.read(dietitianDashboardSummaryProvider).hasError, true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(api.requests, hasLength(1));
    });

    test("Given loaded summary counts, when the user refreshes and the refresh fails, then the summary fetches again and keeps the counts", () async {
      final api = _SummaryApi([
        _counts,
        {
          'assigned_clients': 13,
          'plans_awaiting_review': 2,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
        Exception('offline'),
      ]);
      final container = _container(
        api,
        Stream.value(_account('dietitian-1', 'dietitian')),
      );
      await container.read(dietitianDashboardSummaryProvider.future);
      final notifier = container.read(
        dietitianDashboardSummaryProvider.notifier,
      );

      expect((await notifier.refresh())?.assignedClients, 13);
      expect(
        container.read(dietitianDashboardSummaryProvider).value,
        const DietitianDashboardSummary(
          assignedClients: 13,
          plansAwaitingReview: 2,
          plansToPrepare: 0,
          plansReturned: 0,
        ),
      );

      await expectLater(notifier.refresh(), throwsException);
      final state = container.read(dietitianDashboardSummaryProvider);
      expect(state.hasError, false);
      expect(state.value?.assignedClients, 13);
      expect(api.requests, hasLength(3));
    });

    test("Given the first summary load is in progress, when refresh runs, then it shares that request", () async {
      final api = _SummaryApi([_counts]);
      final container = _container(
        api,
        Stream.value(_account('dietitian-1', 'dietitian')),
      );
      await container.read(accountSessionProvider.future);
      final refreshed = await container
          .read(dietitianDashboardSummaryProvider.notifier)
          .refresh();
      expect(refreshed?.assignedClients, 12);
      expect(api.requests, hasLength(1));
    });

    test("Given a new signed-in account, when the summary loads, then it starts over", () async {
      final session = StreamController<FitNepAccount?>();
      addTearDown(session.close);
      final api = _SummaryApi([
        _counts,
        {
          'assigned_clients': 2,
          'plans_awaiting_review': 0,
          'plans_to_prepare': 0,
          'plans_returned': 0,
        },
      ]);
      final container = _container(api, session.stream);

      session.add(_account('dietitian-1', 'dietitian'));
      await pumpEventQueue();
      expect(
        (await container.read(dietitianDashboardSummaryProvider.future))
            ?.assignedClients,
        12,
      );

      session.add(_account('dietitian-2', 'dietitian'));
      await pumpEventQueue();
      expect(
        (await container.read(dietitianDashboardSummaryProvider.future))
            ?.assignedClients,
        2,
      );

      session.add(null);
      await pumpEventQueue();
      expect(
        await container.read(dietitianDashboardSummaryProvider.future),
        isNull,
      );
      expect(api.requests, hasLength(2));
    });

    test("Given a late answer for the previous account, when it arrives, then it never replaces the current account's answer", () async {
      final session = StreamController<FitNepAccount?>();
      addTearDown(session.close);
      final api = _PendingApi();
      final container = _container(api, session.stream);
      const forA = {
        'assigned_clients': 40,
        'plans_awaiting_review': 7,
        'plans_to_prepare': 0,
        'plans_returned': 0,
      };
      const forB = {
        'assigned_clients': 5,
        'plans_awaiting_review': 1,
        'plans_to_prepare': 0,
        'plans_returned': 0,
      };

      // Dietitian A signs in; A's request is sent and stays open.
      session.add(_account('dietitian-a', 'dietitian'));
      await pumpEventQueue();
      expect(api.pending, hasLength(1));
      expect(container.read(dietitianDashboardSummaryProvider).isLoading, true);

      // The session switches to dietitian B, whose request answers first.
      session.add(_account('dietitian-b', 'dietitian'));
      await pumpEventQueue();
      expect(api.pending, hasLength(2));
      api.pending[1].complete(forB);
      expect(
        await container.read(dietitianDashboardSummaryProvider.future),
        const DietitianDashboardSummary(
          assignedClients: 5,
          plansAwaitingReview: 1,
          plansToPrepare: 0,
          plansReturned: 0,
        ),
      );

      // A's answer arrives afterwards and is dropped.
      api.pending[0].complete(forA);
      await pumpEventQueue();
      final state = container.read(dietitianDashboardSummaryProvider);
      expect(state.hasError, false);
      expect(
        state.value,
        const DietitianDashboardSummary(
          assignedClients: 5,
          plansAwaitingReview: 1,
          plansToPrepare: 0,
          plansReturned: 0,
        ),
      );
      expect(api.pending, hasLength(2));
    });
  });
}
