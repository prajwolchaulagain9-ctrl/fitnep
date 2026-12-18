import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/meal_adherence_summary.dart';
import '../../repo/authorization/authorization_repository.dart';

/// The clock used to choose the last seven Nepal days; overridden in tests.
final mealAdherenceClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The client's own meal adherence for the last seven Nepal days, today
/// included. One audited read per load; the server decides access and every
/// percentage, so nothing is calculated here.
final clientMealAdherenceProvider = FutureProvider.autoDispose
    .family<MealAdherenceReport, String>((ref, uid) async {
      final range = mealAdherenceRange(ref.watch(mealAdherenceClockProvider)());
      final data = await ref
          .watch(authorizationRepositoryProvider)
          .request(
            'clients/${Uri.encodeComponent(uid)}/meal-adherence',
            query: {'from': range.from, 'to': range.to},
          );
      return MealAdherenceReport.fromJson(data, from: range.from, to: range.to);
    }, retry: (_, _) => null);
