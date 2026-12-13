import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/dietitians/dietitian_dashboard_summary.dart';
import '../authorization/authorization_repository.dart';

abstract class DietitianDashboardRepository {
  /// The signed-in dietitian's Home counts. Refused (403) for other roles.
  Future<DietitianDashboardSummary> summary();
}

class DefaultDietitianDashboardRepository
    implements DietitianDashboardRepository {
  DefaultDietitianDashboardRepository(this._authorizationRepository);

  final AuthorizationRepository _authorizationRepository;

  @override
  Future<DietitianDashboardSummary> summary() async {
    final response = await _authorizationRepository.request(
      'dietitian/dashboard-summary',
    );
    return DietitianDashboardSummary.fromJson(response);
  }
}

final dietitianDashboardRepositoryProvider =
    Provider<DietitianDashboardRepository>(
      (ref) => DefaultDietitianDashboardRepository(
        ref.read(authorizationRepositoryProvider),
      ),
    );
