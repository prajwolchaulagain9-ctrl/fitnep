import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../../../model/dietitians/pending_intake_review.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/pending_intake_reviews_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';

/// The assigned clients whose intake waits for this dietitian's review,
/// longest waiting first. A row opens the existing intake review page.
class PendingIntakeReviewsPage extends ConsumerStatefulWidget {
  const PendingIntakeReviewsPage({super.key});

  static const keyPrefix = 'pending_intake_reviews';

  @override
  ConsumerState<PendingIntakeReviewsPage> createState() =>
      _PendingIntakeReviewsPageState();
}

class _PendingIntakeReviewsPageState
    extends ConsumerState<PendingIntakeReviewsPage> {
  bool _loadingMore = false;

  Future<void> _refresh() async {
    refreshPendingIntakeReviews(
      ProviderScope.containerOf(context, listen: false),
    );
    await ref
        .read(pendingIntakeReviewsProvider.future)
        .then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    try {
      await ref.read(pendingIntakeReviewsProvider.notifier).loadMore();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'load more intake reviews'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const prefix = PendingIntakeReviewsPage.keyPrefix;
    final page = ref.watch(pendingIntakeReviewsProvider);
    return Scaffold(
      appBar: const FitAppBar(title: 'Pending intake reviews'),
      body: page.when(
        // A failed refresh shows the error, never a list that may be out of
        // date: access to a client can have ended.
        skipError: false,
        loading: () => const FitLoadingState(label: 'Loading intake reviews'),
        error: (error, _) => FitErrorState(
          key: const Key('${prefix}_error'),
          title: 'Could not load intake reviews',
          message: friendlyErrorMessage(error, action: 'load intake reviews'),
          onRetry: _refresh,
        ),
        data: (value) => FitPageList(
          onRefresh: _refresh,
          children: value.reviews.isEmpty
              ? const [
                  FitEmptyState(
                    key: Key('${prefix}_empty'),
                    icon: Icons.task_alt_rounded,
                    title: 'No intake forms to review',
                    message:
                        'New and updated intake forms from your clients will '
                        'appear here.',
                  ),
                ]
              : [
                  Text(
                    'Longest waiting first.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FitCardColumn(
                    children: [
                      for (final review in value.reviews)
                        _ReviewCard(review: review),
                    ],
                  ),
                  if (value.nextCursor != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    if (_loadingMore)
                      const Center(child: FitSpinner())
                    else
                      OutlinedButton(
                        key: const Key('${prefix}_more'),
                        onPressed: _loadMore,
                        child: const Text('Load more'),
                      ),
                  ],
                ],
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.review});

  final PendingIntakeReview review;

  @override
  Widget build(BuildContext context) {
    final submitted = review.submittedAt.toLocal();
    return FitActionCard(
      key: Key('${PendingIntakeReviewsPage.keyPrefix}_${review.clientId}'),
      icon: Icons.assignment_outlined,
      tone: FitTone.warning,
      title: review.clientName,
      subtitle:
          '${review.version > 1 ? 'Updated' : 'Submitted'} '
          '${formatDate(submitted)} · ${timeago.format(submitted)}',
      onTap: () => context.pushNamed(
        AppRoutes.dietitianClientIntakeName,
        pathParameters: {'id': review.clientId},
      ),
    );
  }
}
