import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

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
    final text = Theme.of(context).textTheme;
    final revisionContext = this.revisionContext;
    return FitNotice(
      key: const Key('plan_changes_requested'),
      tone: FitTone.warning,
      icon: Icons.rate_review_outlined,
      title: 'Changes requested',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.sm,
        children: [
          if (revisionContext != null) ...[
            ..._details(revisionContext),
            const Divider(height: 1),
            Text('Reviewer comments', style: _onTint(context, text.labelLarge)),
          ],
          Text(plan!['return_reason'] as String),
          if (revisionContext != null)
            Text(
              'Saving reopens this plan as a draft. It is not published '
              'until staff approve it.',
              style: _onTint(context, text.bodySmall),
            ),
        ],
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
    final reviewerLabel = reviewer is String && reviewer.trim().isNotEmpty
        ? reviewer.trim()
        : null;
    final returnedOn = returnedAt == null
        ? 'Date not recorded'
        : formatDateTime(returnedAt.toLocal());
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
      _RevisionDetail(label: 'Returned on', value: returnedOn),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: _onTint(context, Theme.of(context).textTheme.labelSmall),
        ),
        Text(value),
      ],
    );
  }
}

/// [style] in the notice's own text colour.
TextStyle? _onTint(BuildContext context, TextStyle? style) =>
    style?.copyWith(color: DefaultTextStyle.of(context).style.color);
