import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/role_permissions.dart';
import '../../model/dietitians/pending_intake_review.dart';
import '../../repo/dietitian/dietitian_dashboard_repository.dart';
import '../authorization/account_session.dart';
import 'dietitian_dashboard_summary_controller.dart';
import 'dietitian_task_summary_controller.dart';

/// The intakes waiting for the signed-in dietitian's review, loaded only while
/// the list is open: each page is an audited health read of the clients on it.
/// Other roles never send the request.
class PendingIntakeReviewsController
    extends AsyncNotifier<PendingIntakeReviewPage> {
  @override
  Future<PendingIntakeReviewPage> build() async {
    final dietitian = await ref.watch(
      accountSessionProvider.selectAsync(
        (account) => account?.role == FitNepRole.dietitian ? account!.id : null,
      ),
    );
    if (dietitian == null) {
      return (reviews: const <PendingIntakeReview>[], nextCursor: null);
    }
    return ref.read(dietitianDashboardRepositoryProvider).pendingReviews();
  }

  /// Adds the next page. A failure goes to the caller and keeps the list. An
  /// answer that arrives after the list was loaded again is dropped.
  Future<void> loadMore() async {
    final shown = state.value;
    final cursor = shown?.nextCursor;
    if (shown == null || cursor == null) return;
    final next = await ref
        .read(dietitianDashboardRepositoryProvider)
        .pendingReviews(after: cursor);
    if (!ref.mounted || !identical(state.value?.reviews, shown.reviews)) return;
    state = AsyncData((
      reviews: [...shown.reviews, ...next.reviews],
      nextCursor: next.nextCursor,
    ));
  }
}

final pendingIntakeReviewsProvider =
    AsyncNotifierProvider.autoDispose<
      PendingIntakeReviewsController,
      PendingIntakeReviewPage
    >(PendingIntakeReviewsController.new, retry: (_, _) => null);

/// Loads the open list and the Home figures again after a review was saved, or
/// may have been. A provider that is not in use stays unloaded.
void refreshPendingIntakeReviews(ProviderContainer container) {
  container.invalidate(pendingIntakeReviewsProvider);
  container.invalidate(dietitianDashboardSummaryProvider);
  container.invalidate(dietitianTaskSummaryProvider);
}
