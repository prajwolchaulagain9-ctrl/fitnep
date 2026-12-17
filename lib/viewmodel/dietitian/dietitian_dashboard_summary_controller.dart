import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/role_permissions.dart';
import '../../model/dietitians/dietitian_dashboard_summary.dart';
import '../../repo/dietitian/dietitian_dashboard_repository.dart';
import '../authorization/account_session.dart';

/// The dietitian Home counts (assigned clients, plans awaiting review).
///
/// Like the own profile, it is kept alive for the signed-in account and
/// fetched once: Home visits do not repeat the request, and nothing polls
/// or retries automatically. [refresh] (pull-to-refresh or Try again)
/// fetches again. It is `null` for signed-out people and every role other
/// than dietitian, which never send the request, and it resets when the
/// signed-in account changes.
class DietitianDashboardSummaryController
    extends AsyncNotifier<DietitianDashboardSummary?> {
  String? _uid;

  @override
  Future<DietitianDashboardSummary?> build() async {
    // Waits for the session's first value, then rebuilds only when the
    // signed-in dietitian changes.
    final dietitian = await ref.watch(
      accountSessionProvider.selectAsync(
        (account) => account?.role == FitNepRole.dietitian ? account!.id : null,
      ),
    );
    _uid = dietitian;
    if (dietitian == null) return null;
    return ref.read(dietitianDashboardRepositoryProvider).summary();
  }

  /// Loads the counts again. On success the state shows the new counts; on
  /// failure the state (including earlier counts) is kept and the error is
  /// passed to the caller, which can show it.
  Future<DietitianDashboardSummary?> refresh() async {
    // The first load is already a fresh request; share it instead of
    // sending a second one.
    if (state.isLoading && !state.hasValue) return future;
    final uid = _uid;
    if (uid == null) return null;
    final summary = await ref
        .read(dietitianDashboardRepositoryProvider)
        .summary();
    // A late answer for an account that has since changed is dropped.
    if (ref.mounted && _uid == uid) state = AsyncData(summary);
    return summary;
  }
}

final dietitianDashboardSummaryProvider =
    AsyncNotifierProvider<
      DietitianDashboardSummaryController,
      DietitianDashboardSummary?
    >(DietitianDashboardSummaryController.new, retry: (_, _) => null);
