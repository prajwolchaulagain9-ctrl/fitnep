import '../../model/client/published_diet_plan.dart';
import 'authorization_repository.dart';

Future<List<PublishedDietPlan>> loadPublishedDietPlans(
  AuthorizationRepository repository,
  String clientId,
) async {
  final rows = await repository.all(
    'clients/${Uri.encodeComponent(clientId)}/diet-plans',
    'plans',
  );
  final plans = [for (final row in rows) ?PublishedDietPlan.fromJson(row)];
  plans.sort((first, second) {
    final firstDate = first.publishedAt ?? first.createdAt;
    final secondDate = second.publishedAt ?? second.createdAt;
    final byDate = switch ((firstDate, secondDate)) {
      (final a?, final b?) => b.compareTo(a),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    };
    return byDate == 0 ? first.id.compareTo(second.id) : byDate;
  });
  return List.unmodifiable(plans);
}
