import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/assigned_client.dart';
import '../../model/authorization/diet_plan.dart';
import '../../model/authorization/account.dart';
import '../../repo/authorization/authorization_repository.dart';
import 'authorization_refresh.dart';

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
    .family<List<Map<String, dynamic>>, ({String clientId, String viewerId})>((
      ref,
      access,
    ) async {
      ref.watch(authorizationEpochProvider);
      final plans = await ref
          .watch(authorizationRepositoryProvider)
          .all(
            'clients/${Uri.encodeComponent(access.clientId)}/diet-plans',
            'plans',
          );
      final previousPlans = plans.where((plan) {
        final days = plan['days'] ?? plan['meal_days'];
        return days is List && days.length == DietPlanDay.count;
      }).toList();
      previousPlans.sort((a, b) {
        final firstPublished = a['status'] == 'published';
        final secondPublished = b['status'] == 'published';
        if (firstPublished != secondPublished) return firstPublished ? -1 : 1;
        return (dietPlanHistoryDate(b)?.millisecondsSinceEpoch ?? 0).compareTo(
          dietPlanHistoryDate(a)?.millisecondsSinceEpoch ?? 0,
        );
      });
      return previousPlans;
    });

DateTime? dietPlanHistoryDate(Map<String, dynamic> plan) => DateTime.tryParse(
  (plan['published_at'] ?? plan['created_at']) as String? ?? '',
);
