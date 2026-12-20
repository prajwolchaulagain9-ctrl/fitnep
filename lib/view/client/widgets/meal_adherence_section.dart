import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/progress_views.dart';

/// The client's meal adherence for the last seven days, from the server's
/// counts. Read-only, and never shows meal names or plan content.
class MealAdherenceSection extends ConsumerWidget {
  const MealAdherenceSection({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adherence = ref.watch(clientMealAdherenceProvider(clientId));
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return adherence.when(
      loading: () => const FitLoadingState(),
      error: (_, _) => FitCard(
        key: const Key('client_wellness_adherence_error'),
        child: FitInlineError(
          message: 'Your meal adherence could not be loaded.',
          retryKey: const Key('client_wellness_adherence_retry'),
          onRetry: () => ref.invalidate(clientMealAdherenceProvider(clientId)),
        ),
      ),
      data: (report) => report.hasAnyPlan
          ? FitCard(
              key: const Key('client_wellness_adherence'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Text('Last 7 days', style: theme.textTheme.labelLarge),
                  MealAdherenceView(
                    reader: ProgressReader.client,
                    report: report,
                  ),
                ],
              ),
            )
          : FitCard(
              key: const Key('client_wellness_adherence_empty'),
              child: Text(
                'No meals were planned for you in the last 7 days. Your '
                'adherence will appear here once your published meal plan '
                'has meals.',
                style: muted,
              ),
            ),
    );
  }
}
