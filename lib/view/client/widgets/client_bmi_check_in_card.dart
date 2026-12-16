import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/notifications/weight_reminder_schedule.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

class ClientBmiCheckInCard extends ConsumerWidget {
  const ClientBmiCheckInCard({
    required this.clientId,
    this.dueOnly = false,
    super.key,
  });

  final String clientId;
  final bool dueOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = clientBmiCheckInProvider(clientId);
    final state = ref.watch(provider);
    final checkIn = state.asData?.value;
    final now = DateTime.now();
    final period = checkIn?.periodAt(now);
    final canRecord = checkIn?.isDueAt(now) ?? false;
    if (dueOnly && !canRecord) return const SizedBox.shrink();

    final localizations = MaterialLocalizations.of(context);
    String formatDate(DateTime instant) =>
        localizations.formatMediumDate(nepalWallClock(instant));
    final reading = checkIn?.reading;
    final status = switch (period?.status) {
      WeightUpdateStatus.upcoming => ('Upcoming', FitTone.info),
      WeightUpdateStatus.due => ('Due today', FitTone.warning),
      WeightUpdateStatus.overdue => ('Overdue', FitTone.warning),
      WeightUpdateStatus.completed => ('Recorded', FitTone.success),
      null => null,
    };
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.event_available_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'BMI check-in',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          if (state.hasError) ...[
            const Text('Could not load your BMI check-in.'),
            TextButton(
              onPressed: () => ref.invalidate(provider),
              child: const Text('Try again'),
            ),
          ] else if (state.isLoading)
            const LinearProgressIndicator(
              semanticsLabel: 'Loading BMI check-in',
            )
          else if (period == null || status == null)
            const Text(
              'Check-ins start 15 days after your first meal plan is published.',
            )
          else ...[
            StatusChip(label: status.$1, tone: status.$2),
            if (period.status == WeightUpdateStatus.completed &&
                reading != null)
              Text(
                '${reading.bmi.toStringAsFixed(1)} kg/m² recorded '
                'on ${formatDate(reading.recordedAt)}',
              ),
            Text(switch (period.status) {
              WeightUpdateStatus.upcoming =>
                'First check-in ${formatDate(period.dueAt)}',
              WeightUpdateStatus.completed =>
                'Next check-in ${formatDate(period.nextDueAt)}',
              _ => 'Check-in due ${formatDate(period.dueAt)}',
            }),
            if (canRecord)
              FilledButton.tonalIcon(
                onPressed: () => context.pushNamed(
                  AppRoutes.intakeEditorName,
                  queryParameters: {AppRoutes.bmiCheckInQuery: 'true'},
                ),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Record check-in'),
              ),
          ],
        ],
      ),
    );
  }
}
