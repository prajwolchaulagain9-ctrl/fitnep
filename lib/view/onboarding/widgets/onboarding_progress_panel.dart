import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/onboarding/onboarding_journey.dart';

/// The client's own six-step onboarding progress.
///
/// The app reads records through the API, so updates arrive by invalidating
/// the provider: on resume, on refresh, and on a short visible-only poll.
class ClientOnboardingProgressCard extends ConsumerStatefulWidget {
  const ClientOnboardingProgressCard({
    required this.clientId,
    this.compact = false,
    this.assigned = false,
    super.key,
  });

  final String clientId;
  final bool compact;

  /// True when a staff member is viewing an assigned client, which reads the
  /// assignment-scoped endpoint so intake and plan redaction still applies.
  final bool assigned;

  @override
  ConsumerState<ClientOnboardingProgressCard> createState() =>
      _ClientOnboardingProgressCardState();
}

class _ClientOnboardingProgressCardState
    extends ConsumerState<ClientOnboardingProgressCard>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  void _refresh() {
    if (widget.assigned) {
      ref.invalidate(assignedOnboardingJourneyProvider(widget.clientId));
    } else {
      ref.invalidate(clientOnboardingJourneyProvider(widget.clientId));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.assigned
        ? ref.watch(assignedOnboardingJourneyProvider(widget.clientId))
        : ref.watch(clientOnboardingJourneyProvider(widget.clientId));
    return progress.when(
      loading: () => const Card(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (error, _) => OnboardingProgressError(onRetry: _refresh),
      data: (journey) =>
          OnboardingProgressPanel(journey: journey, compact: widget.compact),
    );
  }
}

class OnboardingProgressError extends StatelessWidget {
  const OnboardingProgressError({required this.onRetry, super.key});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Onboarding progress is unavailable.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

class OnboardingProgressPanel extends StatelessWidget {
  const OnboardingProgressPanel({
    required this.journey,
    this.compact = false,
    super.key,
  });

  final ClientOnboardingJourney journey;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = journey.total == 0
        ? 0.0
        : journey.completedCount / journey.total;
    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 16 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Onboarding progress',
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              journey.isComplete
                  ? 'All ${journey.total} steps completed.'
                  : '${journey.completedCount} of ${journey.total} steps completed.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
              semanticsLabel: 'Onboarding progress',
            ),
            SizedBox(height: compact ? 14 : 18),
            for (final step in journey.steps)
              Padding(
                padding: EdgeInsets.symmetric(vertical: compact ? 4 : 6),
                child: _StepRow(
                  step: step,
                  current: step.key == journey.currentStepKey,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.current});

  final ClientOnboardingStep step;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, color) = switch (step.state) {
      OnboardingStepState.completed => (
        Icons.check_circle_rounded,
        colors.primary,
      ),
      OnboardingStepState.inProgress => (
        Icons.pending_rounded,
        colors.tertiary,
      ),
      OnboardingStepState.notStarted => (
        Icons.radio_button_unchecked_rounded,
        colors.outline,
      ),
    };
    final statusLabel = step.redacted ? 'Not shared' : step.state.label;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: step.state == OnboardingStepState.completed
                ? colors.primaryContainer
                : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              statusLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: step.state == OnboardingStepState.completed
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
                letterSpacing: 0,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
