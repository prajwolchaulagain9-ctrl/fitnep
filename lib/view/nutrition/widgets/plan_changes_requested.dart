import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// The reviewer's latest correction note, shown read-only above a plan editor
/// while the dietitian works on the changes. Draws nothing without a note.
class PlanChangesRequested extends StatelessWidget {
  const PlanChangesRequested({required this.plan, super.key});

  final Map<String, dynamic>? plan;

  static bool isNeeded(Map<String, dynamic>? plan) =>
      plan?['return_reason'] is String;

  @override
  Widget build(BuildContext context) {
    if (!isNeeded(plan)) return const SizedBox.shrink();
    final colors = fitToneColors(context, FitTone.warning);
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      key: const Key('plan_changes_requested'),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Changes requested',
              style: text.titleSmall?.copyWith(color: colors.foreground),
            ),
            const SizedBox(height: 4),
            Text(
              plan!['return_reason'] as String,
              style: text.bodyMedium?.copyWith(color: colors.foreground),
            ),
          ],
        ),
      ),
    );
  }
}
