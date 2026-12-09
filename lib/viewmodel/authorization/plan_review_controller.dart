import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/plan_review.dart';
import '../../repo/authorization/authorization_repository.dart';

final planReviewQueueProvider =
    FutureProvider.autoDispose<List<PlanReviewSummary>>((ref) async {
      return ref.watch(authorizationRepositoryProvider).planReviews();
    });

final planReviewDetailProvider = FutureProvider.autoDispose
    .family<PlanReviewDetail, String>((ref, planId) async {
      return ref.watch(authorizationRepositoryProvider).planReview(planId);
    });

final planCommentsProvider = FutureProvider.autoDispose
    .family<PlanDiscussion, String>((ref, planId) async {
      return ref.watch(authorizationRepositoryProvider).planComments(planId);
    });
