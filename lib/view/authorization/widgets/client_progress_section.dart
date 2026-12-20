import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/weight_progress.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../shared/progress_views.dart';

/// A client's shared progress for their assigned dietitian:
/// weight trend and meal adherence, read-only.
///
/// The server decides access on every read (current assignment, privacy
/// acceptance and the relevant sharing preference). This section only
/// shows what the server returns and explains a refusal.
class ClientProgressSection extends StatelessWidget {
  const ClientProgressSection({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('client_progress_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(
          title: 'Progress',
          subtitle:
              'Weight and meal adherence use separate sharing preferences.',
        ),
        const SizedBox(height: 12),
        _WeightProgressCard(clientId: clientId),
        const SizedBox(height: 12),
        _AdherenceProgressCard(clientId: clientId),
      ],
    );
  }
}

/// A refused read (403) means the client is not sharing, or the viewer is no
/// longer on the care team; anything else is a loading failure.
class _ProgressError extends StatelessWidget {
  const _ProgressError({
    required this.error,
    required this.subject,
    required this.sharingLabel,
    required this.onRetry,
    required this.retryKey,
  });

  final Object error;
  final String subject;
  final String sharingLabel;
  final VoidCallback onRetry;
  final Key retryKey;

  @override
  Widget build(BuildContext context) {
    final refused =
        error is AuthorizationRequestFailure &&
        (error as AuthorizationRequestFailure).statusCode == 403;
    return FitInlineError(
      message: refused
          ? '$subject is not available. The client is not sharing '
                '$sharingLabel, or you are not on their current care team.'
          : '$subject could not be loaded.',
      retryKey: retryKey,
      onRetry: onRetry,
    );
  }
}

class _WeightProgressCard extends ConsumerStatefulWidget {
  const _WeightProgressCard({required this.clientId});

  final String clientId;

  @override
  ConsumerState<_WeightProgressCard> createState() =>
      _WeightProgressCardState();
}

class _WeightProgressCardState extends ConsumerState<_WeightProgressCard> {
  /// Chosen on the page only: changing it never reloads the history.
  WeightPeriod _period = WeightPeriod.week;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(clientWeightHistoryProvider(widget.clientId));
    return FitCard(
      key: const Key('client_progress_weight'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Weight trend', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          history.when(
            loading: () => const FitLoadingState(),
            error: (error, _) => _ProgressError(
              error: error,
              subject: 'Weight history',
              sharingLabel: 'nutrition records',
              retryKey: const Key('client_progress_weight_retry'),
              onRetry: () => ref.invalidate(
                clientMeasurementHistoryProvider(widget.clientId),
              ),
            ),
            data: _trend,
          ),
        ],
      ),
    );
  }

  Widget _trend(List<WeightEntry> entries) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (entries.isEmpty) {
      return Text(
        'No weight history yet. Weights come from the client\'s submitted '
        'health intake.',
        style: muted,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        Text(
          'Latest recorded weight: '
          '${formatMeasurement(entries.last.weightKg)} kg, '
          '${localizations.formatMediumDate(nepalDate(entries.last.recordedAt))}',
          style: theme.textTheme.bodyMedium,
        ),
        WeightTrendView(
          reader: ProgressReader.careTeam,
          entries: entries,
          period: _period,
          onPeriod: (period) => setState(() => _period = period),
        ),
      ],
    );
  }
}

class _AdherenceProgressCard extends ConsumerWidget {
  const _AdherenceProgressCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final adherence = ref.watch(clientMealAdherenceProvider(clientId));
    return FitCard(
      key: const Key('client_progress_adherence'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Meal plan adherence, last 7 days',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          adherence.when(
            loading: () => const FitLoadingState(),
            error: (error, _) => _ProgressError(
              error: error,
              subject: 'Meal adherence',
              sharingLabel: 'meal adherence',
              retryKey: const Key('client_progress_adherence_retry'),
              onRetry: () =>
                  ref.invalidate(clientMealAdherenceProvider(clientId)),
            ),
            data: (report) => report.hasAnyPlan
                ? MealAdherenceView(
                    reader: ProgressReader.careTeam,
                    report: report,
                  )
                : Text(
                    'No meals were planned for this client in the last 7 '
                    'days.',
                    key: const Key('client_progress_adherence_empty'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
