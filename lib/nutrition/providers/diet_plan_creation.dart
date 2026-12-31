import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/models/assigned_client.dart';
import '../../account/models/account.dart';
import '../../shared/data/authorization_repository.dart';
import '../../account/providers/authorization_refresh.dart';

final dietPlanClientsProvider = FutureProvider.autoDispose
    .family<List<AssignedClient>, String>((ref, _) async {
      ref.watch(authorizationEpochProvider);
      final repository = ref.watch(authorizationRepositoryProvider);
      final clients = <String, AssignedClient>{};
      final seenCursors = <String>{};
      String? after;
      do {
        final page = await repository.assignedClients(after: after);
        clients.addEntries(
          page.clients.map((client) => MapEntry(client.id, client)),
        );
        after = page.nextCursor;
        if (after != null && !seenCursors.add(after)) {
          throw const AuthorizationFailure('Could not load the next page.');
        }
      } while (after != null);
      return clients.values.toList();
    });

final fifteenDayPlanHistoryProvider = FutureProvider.autoDispose
    .family<
      List<Map<String, dynamic>>,
      ({String clientId, String viewerId, String? recentPlanId})
    >((ref, access) async {
      ref.watch(authorizationEpochProvider);
      final repository = ref.watch(authorizationRepositoryProvider);
      final previousPlans = [
        ...await repository.all(
          'clients/${Uri.encodeComponent(access.clientId)}/diet-plans',
          'plans',
        ),
      ];
      final recentId = access.recentPlanId;
      if (recentId != null &&
          !previousPlans.any((plan) => plan['id'] == recentId)) {
        try {
          final result = await repository.request(
            'diet-plans/${Uri.encodeComponent(recentId)}',
          );
          if (result['diet_plan'] case final Map<String, dynamic> plan
              when plan['id'] == recentId) {
            previousPlans.add(plan);
          }
        } on AuthorizationRequestFailure catch (error) {
          if (error.statusCode != 403 && error.statusCode != 404) rethrow;
        }
      }
      previousPlans.sort((a, b) {
        final firstPublished = isVisiblePublishedPlan(a);
        final secondPublished = isVisiblePublishedPlan(b);
        if (firstPublished != secondPublished) return firstPublished ? -1 : 1;
        return (dietPlanHistoryDate(b)?.millisecondsSinceEpoch ?? 0).compareTo(
          dietPlanHistoryDate(a)?.millisecondsSinceEpoch ?? 0,
        );
      });
      return previousPlans;
    });

bool isVisiblePublishedPlan(Map<String, dynamic> plan) =>
    plan['status'] == 'published' && plan['publication_locked'] != true;

DateTime? dietPlanHistoryDate(Map<String, dynamic> plan) => DateTime.tryParse(
  (plan['published_at'] ?? plan['created_at']) as String? ?? '',
);
