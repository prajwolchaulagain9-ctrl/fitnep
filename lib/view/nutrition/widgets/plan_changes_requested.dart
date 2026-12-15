import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// Extra context shown while a returned plan is being revised. The reviewer
/// note always comes from the plan document; this only adds the client and
/// version details the dietitian needs while editing.
class ReturnedPlanRevisionContext {
  const ReturnedPlanRevisionContext({this.clientId, this.clientName});

  final String? clientId;
  final String? clientName;
}

/// The reviewer's latest correction note, shown read-only above a plan editor
/// while the dietitian works on the changes. Draws nothing without a note.
class PlanChangesRequested extends StatelessWidget {
  const PlanChangesRequested({
    required this.plan,
    this.revisionContext,
    super.key,
  });

  final Map<String, dynamic>? plan;
  final ReturnedPlanRevisionContext? revisionContext;

  static bool isNeeded(Map<String, dynamic>? plan) =>
      plan?['return_reason'] is String;

  @override
  Widget build(BuildContext context) {
    if (!isNeeded(plan)) return const SizedBox.shrink();
    final colors = fitToneColors(context, FitTone.warning);
    final text = Theme.of(context).textTheme;
    final revisionContext = this.revisionContext;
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
            if (revisionContext != null) ...[
              const SizedBox(height: 8),
              ..._details(revisionContext),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Text(
                'Reviewer comments',
                style: text.labelLarge?.copyWith(color: colors.foreground),
              ),
              const SizedBox(height: 4),
            ] else
              const SizedBox(height: 4),
            Text(
              plan!['return_reason'] as String,
              style: text.bodyMedium?.copyWith(color: colors.foreground),
            ),
            if (revisionContext != null) ...[
              const SizedBox(height: 8),
              Text(
                'Saving reopens this plan as a draft. It is not published '
                'until staff approve it.',
                style: text.bodySmall?.copyWith(color: colors.foreground),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _details(ReturnedPlanRevisionContext revisionContext) {
    final plan = this.plan!;
    final client = [
      revisionContext.clientName,
      revisionContext.clientId,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    final reviewer = plan['returned_by_name'];
    final returnedAt = DateTime.tryParse('${plan['returned_at'] ?? ''}');
    final reviewerLabel = switch ((reviewer, returnedAt)) {
      (final String name, final DateTime at) when name.trim().isNotEmpty =>
        '$name · ${DateFormat.yMMMd().add_jm().format(at.toLocal())}',
      (final String name, _) when name.trim().isNotEmpty => name,
      (_, final DateTime at) => DateFormat.yMMMd().add_jm().format(
        at.toLocal(),
      ),
      _ => null,
    };
    final version = plan['version'];
    return [
      _RevisionDetail(
        label: 'Client',
        value: client.isEmpty ? 'Client not recorded' : client,
      ),
      _RevisionDetail(
        label: 'Plan',
        value: plan['title'] as String? ?? 'Diet plan',
      ),
      if (version != null)
        _RevisionDetail(label: 'Version', value: 'Version $version'),
      const _RevisionDetail(label: 'Previous status', value: 'Returned'),
      if (reviewerLabel != null)
        _RevisionDetail(label: 'Reviewer', value: reviewerLabel),
    ];
  }
}

class _RevisionDetail extends StatelessWidget {
  const _RevisionDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    final colors = fitToneColors(context, FitTone.warning);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: styles.labelSmall?.copyWith(
              color: colors.foreground.withValues(alpha: 0.75),
            ),
          ),
          Text(
            value,
            style: styles.bodyMedium?.copyWith(color: colors.foreground),
          ),
        ],
      ),
    );
  }
}
