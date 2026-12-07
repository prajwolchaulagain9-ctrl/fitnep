import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../repo/authorization/authorization_repository.dart';

final clientDailyMealsProvider = FutureProvider.autoDispose
    .family<List<ClientMeal>, String>((ref, clientId) async {
      final plans = await ref
          .watch(authorizationRepositoryProvider)
          .all('clients/${Uri.encodeComponent(clientId)}/diet-plans', 'plans');
      return clientMealsForDate(plans, DateTime.now());
    }, retry: (_, _) => null);
