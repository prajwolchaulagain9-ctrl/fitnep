import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/api_client.dart';
import '../../shared/data/api_client_provider.dart';

import 'package:dio/dio.dart';

class ClientFlag {
  ClientFlag(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['name'] as String,
      missingMeals = row['missing_meals'] as bool,
      overdueWeight = row['overdue_weight'] as bool,
      inactiveDays = row['days_inactive'] as int?,
      canChat = row['can_chat'] as bool;

  final String id, name;
  final bool missingMeals, overdueWeight, canChat;
  final int? inactiveDays;
}

typedef ClientFlags = ({
  List<ClientFlag> clients,
  int mealDays,
  int inactiveDays,
});

final clientFlagsProvider = FutureProvider.autoDispose
    .family<ClientFlags, String>((ref, uid) async {
      final response = await ref
          .watch(apiClientProvider)
          .dio
          .get<Map<String, dynamic>>(
            'staff/client-flags',
            options: Options(extra: {ApiClient.expectedAccountUid: uid}),
          );
      final data = response.data!['data'] as Map<String, dynamic>;
      return (
        clients: (data['clients'] as List)
            .cast<Map<String, dynamic>>()
            .map(ClientFlag.new)
            .toList(),
        mealDays: data['meal_days'] as int,
        inactiveDays: data['inactive_days'] as int,
      );
    });
