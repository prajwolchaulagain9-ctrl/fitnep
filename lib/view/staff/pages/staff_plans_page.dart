import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/staff_client_directory.dart';

/// The staff Plans tab: plan reviews for staff who may review plans, then
/// the assigned clients, each opening that client's existing plans page.
/// There is no cross-client list of plans in the backend, so none is shown.
class StaffPlansPage extends ConsumerWidget {
  const StaffPlansPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mayReview =
        ref
            .watch(routeSessionProvider)
            .value
            ?.authorization
            .hasPermission('review_plans') ??
        false;
    return StaffClientDirectoryPage(
      title: 'Plans',
      intro: 'Choose a client to view their diet plans.',
      header: mayReview
          ? FitCard(
              key: const Key('staff_plans_reviews'),
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: const IconBadge(icon: Icons.fact_check_outlined),
                title: const Text('Plan reviews'),
                subtitle: const Text('Submitted plans waiting for review'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(AppRoutes.planReviews),
              ),
            )
          : null,
      onOpen: (client) => context.push(AppRoutes.staffClientPlans(client.id)),
    );
  }
}
