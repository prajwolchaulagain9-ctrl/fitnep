import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../../../model/authorization/plan_review.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authorization/plan_review_controller.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// Every submitted plan the signed-in reviewer may see, oldest first.
class PlanReviewQueuePage extends ConsumerWidget {
  const PlanReviewQueuePage({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(planReviewQueueProvider);
    await ref
        .read(planReviewQueueProvider.future)
        .then<void>((_) {}, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider).value;
    final allowed =
        session?.authorization.hasPermission('review_plans') ?? false;
    if (!allowed) {
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('Plan reviews'),
          actions: const [TopBackButton()],
        ),
        body: const Center(
          child: Text('You do not have permission to access this feature.'),
        ),
      );
    }
    final reviews = ref.watch(planReviewQueueProvider);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Plan reviews'),
        actions: [
          IconButton(
            tooltip: 'Refresh plans waiting for review',
            onPressed: () => _refresh(ref),
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      // Staff come here from Plans or Home and get a back button instead.
      drawer: session?.role == FitNepRole.staff
          ? null
          : const RoleNavigationDrawer(),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: RefreshIndicator(
              onRefresh: () => _refresh(ref),
              child: reviews.when(
                loading: () => ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 120),
                    Center(child: CircularProgressIndicator()),
                  ],
                ),
                error: (error, _) => ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [
                    FitErrorState(
                      title: 'Could not load the review queue',
                      message: friendlyErrorMessage(
                        error,
                        action: 'load plans waiting for review',
                      ),
                      onRetry: () => _refresh(ref),
                    ),
                  ],
                ),
                data: (items) => ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    16 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    Text(
                      items.isEmpty
                          ? 'Plans waiting for review'
                          : '${items.length} ${items.length == 1 ? 'plan' : 'plans'} waiting',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Oldest submissions appear first.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (items.isEmpty)
                      const FitCard(
                        key: Key('plan_reviews_empty'),
                        child: Row(
                          children: [
                            IconBadge(
                              icon: Icons.task_alt_rounded,
                              tone: FitTone.success,
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'No plans are waiting for review right now.',
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      for (final review in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ReviewCard(review: review),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.review});

  final PlanReviewSummary review;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final submittedAt = review.submittedAt?.toLocal();
    final submitted = submittedAt == null
        ? 'Submission time unavailable'
        : 'Submitted ${localizations.formatShortDate(submittedAt)} '
              'at ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(submittedAt))}';
    return FitCard(
      key: ValueKey('plan_review_${review.planId}'),
      onTap: () => context.pushNamed(
        AppRoutes.planReviewDetailName,
        pathParameters: {'id': review.planId},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const IconBadge(icon: Icons.fact_check_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(review.clientName, style: theme.textTheme.titleMedium),
                    Text(
                      review.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Text('Dietitian: ${review.dietitianName}'),
          Text(submitted),
          if (submittedAt != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusChip(
                label: timeago.format(
                  submittedAt,
                  clock: submittedAt.add(
                    Duration(seconds: review.waitingSeconds),
                  ),
                ),
                tone: review.waitingSeconds >= 86400
                    ? FitTone.warning
                    : FitTone.info,
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () => context.pushNamed(
                AppRoutes.planReviewDetailName,
                pathParameters: {'id': review.planId},
              ),
              icon: const Icon(Icons.open_in_new_outlined),
              label: const Text('Open plan'),
            ),
          ),
        ],
      ),
    );
  }
}
