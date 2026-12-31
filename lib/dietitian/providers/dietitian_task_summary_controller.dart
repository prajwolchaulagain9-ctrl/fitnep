import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/role_permissions.dart';
import '../models/dietitian_task_summary.dart';
import '../data/dietitian_dashboard_repository.dart';
import '../../account/providers/account_session.dart';

/// The signed-in dietitian's finished work, loaded each time Home opens. It is
/// null for every other role, which never sends the request.
final dietitianTaskSummaryProvider =
    FutureProvider.autoDispose<DietitianTaskSummary?>((ref) async {
      final dietitian = await ref.watch(
        accountSessionProvider.selectAsync(
          (account) =>
              account?.role == FitNepRole.dietitian ? account!.id : null,
        ),
      );
      if (dietitian == null) return null;
      return ref.read(dietitianDashboardRepositoryProvider).taskSummary();
    }, retry: (_, _) => null);
