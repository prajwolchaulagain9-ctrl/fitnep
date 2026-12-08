import 'dart:async';

import '../../model/client/published_diet_plan.dart';
import 'authorization_repository.dart';
import 'published_diet_plan_cache.dart';

Future<List<PublishedDietPlan>> loadPublishedDietPlans(
  AuthorizationRepository repository,
  String clientId, {
  required PublishedDietPlanCache cache,
  String? sessionId,
}) async {
  final load = cache.beginLoad();
  final List<Map<String, dynamic>> rows;
  try {
    rows = await repository.all(
      'clients/${Uri.encodeComponent(clientId)}/diet-plans',
      'plans',
    );
  } on AuthorizationRequestFailure catch (error) {
    if (error.isAccessDenied) {
      unawaited(cache.finishLoad(clientId, load, null));
    }
    rethrow;
  }
  final plans = [
    for (final row in rows)
      if (PublishedDietPlan.fromJson(row) case final plan?) (plan, row),
  ];
  plans.sort((first, second) {
    final firstPlan = first.$1;
    final secondPlan = second.$1;
    final firstDate = firstPlan.publishedAt ?? firstPlan.createdAt;
    final secondDate = secondPlan.publishedAt ?? secondPlan.createdAt;
    final byDate = switch ((firstDate, secondDate)) {
      (final a?, final b?) => b.compareTo(a),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    };
    return byDate == 0 ? firstPlan.id.compareTo(secondPlan.id) : byDate;
  });
  unawaited(
    cache.finishLoad(
      clientId,
      load,
      plans.firstOrNull?.$2,
      sessionId: sessionId,
    ),
  );
  return List.unmodifiable(plans.map((entry) => entry.$1));
}
