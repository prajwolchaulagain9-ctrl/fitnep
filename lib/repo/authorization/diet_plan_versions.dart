import '../../constants/app_constants.dart';
import 'authorization_repository.dart';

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
      snapshot['status'] == 'draft' ||
      snapshot['title'] is! String ||
      snapshot['description'] is! String ||
      snapshot['foods'] is! List) {
    throw const FormatException('The requested plan version is unavailable.');
  }
  return snapshot;
}

DateTime? dietPlanVersionSavedAt(Map<String, dynamic> version) =>
    DateTime.tryParse(version['saved_at'] as String? ?? '') ??
    DateTime.tryParse(version['created_at'] as String? ?? '');
