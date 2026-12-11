import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/assigned_client.dart';
import '../../model/authorization/diet_plan.dart';
import '../../repo/authorization/authorization_repository.dart';

final dietPlanClientsProvider = FutureProvider.autoDispose
    .family<List<AssignedClient>, String>((ref, _) async {
      final data = await ref
          .watch(authorizationRepositoryProvider)
          .all('clients/assigned', 'clients', query: {'limit': '20'});
      return data.map(AssignedClient.fromJson).toList();
    });

final fifteenDayPlanHistoryProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, ({String clientId, String viewerId})>((
      ref,
      access,
    ) async {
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
      previousPlans.sort(
        (a, b) => (b['created_at'] as String? ?? '').compareTo(
          a['created_at'] as String? ?? '',
        ),
      );
      return previousPlans;
    });
