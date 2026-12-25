import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/dietitians/dietitian_dashboard_summary.dart';
import '../../model/dietitians/dietitian_task_summary.dart';
import '../../model/dietitians/pending_intake_review.dart';
import '../authorization/authorization_repository.dart';

abstract class DietitianDashboardRepository {
  /// The signed-in dietitian's Home counts. Refused (403) for other roles.
  Future<DietitianDashboardSummary> summary();

  /// One page of the assigned clients whose intake waits for review.
  Future<PendingIntakeReviewPage> pendingReviews({String? after});

  /// What the signed-in dietitian finished today and this month.
  Future<DietitianTaskSummary> taskSummary();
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

  @override
  Future<DietitianTaskSummary> taskSummary() async =>
      DietitianTaskSummary.fromJson(
        await _authorizationRepository.request('dietitian/task-summary'),
      );

  @override
  Future<PendingIntakeReviewPage> pendingReviews({String? after}) async {
    final response = await _authorizationRepository.request(
      'dietitian/pending-intake-reviews',
      query: after == null ? null : {'after': after},
    );
    return (
      reviews: [
        for (final row in response['reviews'] as List)
          PendingIntakeReview.fromJson(Map<String, dynamic>.from(row as Map)),
      ],
      nextCursor: response['next_cursor'] as String?,
    );
  }
}

final dietitianDashboardRepositoryProvider =
    Provider<DietitianDashboardRepository>(
      (ref) => DefaultDietitianDashboardRepository(
        ref.read(authorizationRepositoryProvider),
      ),
    );
