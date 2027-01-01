import '../../constants/app_constants.dart';
import '../../shared/data/authorization_repository.dart';

String dietPlanVersionsPath(String planId) =>
    '${AppConstants.dietPlanEndpoint(planId)}/versions';

Future<Map<String, dynamic>> fetchDietPlanVersion(
  AuthorizationRepository repository,
  String planId,
  int version,
) async {
  final response = await repository.request(
    '${dietPlanVersionsPath(planId)}/$version',
  );
  final snapshot = response['diet_plan'];
  if (snapshot is! Map<String, dynamic> ||
      snapshot['id'] != planId ||
      snapshot['version'] != version ||
      snapshot['title'] is! String ||
      snapshot['description'] is! String ||
      snapshot['foods'] is! List) {
    throw const FormatException('The requested plan version is unavailable.');
  }
  return snapshot;
}

Future<int> restoreDietPlanVersion(
  AuthorizationRepository repository,
  String planId,
  int version,
  int revision,
) async {
  final response = await repository.request(
    '${dietPlanVersionsPath(planId)}/$version/restore',
    method: 'POST',
    data: {'revision': revision},
  );
  final restoredVersion = response['version'];
  if (restoredVersion is! int || restoredVersion <= version) {
    throw const FormatException('Could not confirm the restored version.');
  }
  return restoredVersion;
}

DateTime? dietPlanVersionSavedAt(Map<String, dynamic> version) =>
    DateTime.tryParse(version['saved_at'] as String? ?? '') ??
    DateTime.tryParse(version['created_at'] as String? ?? '');
