import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_meals.dart';
import '../../../model/authorization/plan_review.dart';
import '../../../model/nutrition/diet_plan_day.dart' as named;
import '../../../model/nutrition/diet_plan_food.dart' as nutrition;
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authorization/plan_review_controller.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart';
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import '../../nutrition/widgets/plan_comments_section.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/status_badges.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// Reviewer view of one submitted plan. It shows every plan day, the nutrition
/// totals that were stored with the plan, the client's allergies and every
/// acknowledged food warning before the reviewer returns or publishes it.
class PlanReviewPage extends ConsumerStatefulWidget {
  const PlanReviewPage({required this.planId, super.key});

  final String planId;

  @override
  ConsumerState<PlanReviewPage> createState() => _PlanReviewPageState();
}

class _PlanReviewPageState extends ConsumerState<PlanReviewPage> {
  bool _saving = false;
  String? _error;

  Future<void> _act(String action) async {
    if (_saving) return;
    final detail = ref.read(planReviewDetailProvider(widget.planId)).value;
    if (detail == null) return;
    String? reason;
    if (action == 'return') {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => const _ReturnPlanDialog(),
      );
      if (!mounted || reason == null) return;
    } else {
      final approves = detail.plan['status'] == 'submitted';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            approves ? 'Approve and publish this plan?' : 'Publish this plan?',
          ),
          content: const Text(
            'The client will be able to see this plan, and today becomes Day 1.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_publish_plan'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Publish'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final plan = detail.plan;
      final structured = plan['days'] != null || plan['food_items'] != null;
      await ref
          .read(authorizationRepositoryProvider)
          .request(
            'clients/${Uri.encodeComponent(detail.plan['client_id'] as String)}'
            '/diet-plans/${Uri.encodeComponent(widget.planId)}',
            method: 'PATCH',
            data: {
              'action': action,
              if (structured)
                'version': plan['version'] ?? 1
              else
                'revision': plan['revision'],
              'reason': ?reason,
            },
          );
      if (mounted) {
        ref.invalidate(planReviewDetailProvider(widget.planId));
        ref.invalidate(planReviewQueueProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              action == 'publish'
                  ? 'Plan published.'
                  : 'Plan returned to the dietitian with your reason.',
            ),
          ),
        );
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = friendlyErrorMessage(
            failure,
            action: action == 'publish'
                ? 'publish the plan'
                : 'return the plan',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(planReviewDetailProvider(widget.planId));
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Review plan'),
        actions: [
          IconButton(
            tooltip: 'Refresh plan',
            onPressed: _saving
                ? null
                : () {
                    ref.invalidate(planReviewDetailProvider(widget.planId));
                    ref.invalidate(planCommentsProvider(widget.planId));
                  },
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: detail.when(
              loading: () =>
                  const FitLoadingState(label: 'Loading plan review'),
              error: (error, _) => FitErrorState(
                title: 'Could not load the plan',
                message: friendlyErrorMessage(
                  error,
                  action: 'load the plan for review',
                ),
                onRetry: () =>
                    ref.invalidate(planReviewDetailProvider(widget.planId)),
              ),
              data: (review) => _reviewBody(context, review),
            ),
          ),
        ),
      ),
    );
  }

  Widget _reviewBody(BuildContext context, PlanReviewDetail review) {
    final plan = review.plan;
    final status = AssignedClientPlanStatus.fromApi(plan['status']);
    final submitted = status == AssignedClientPlanStatus.submitted;
    final approved = status == AssignedClientPlanStatus.approved;
    final isStaff =
        ref.watch(routeSessionProvider).value?.role == FitNepRole.staff;
    final canPublish = isStaff && (submitted || approved);
    final isAuthor = submitted && review.isAuthor;
    final theme = Theme.of(context);
    final submittedAt = review.submittedAt;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        FitCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StatusChip(
                  label: 'Version ${plan['version'] ?? 1} • ${status.label}',
                  tone: planStatusTone(status),
                ),
              ),
              Text(
                plan['title'] as String? ?? 'Diet plan',
                style: theme.textTheme.headlineSmall,
              ),
              Text('Client: ${review.clientName}'),
              Text('Dietitian: ${review.dietitianName}'),
              if (submittedAt != null)
                Text(
                  'Submitted ${DateFormat.yMMMd().add_jm().format(submittedAt.toLocal())}',
                ),
              if (plan['return_reason'] case final String reason
                  when status == AssignedClientPlanStatus.returned)
                Text('Changes requested: $reason'),
              if (plan['revision_reason'] case final String reason
                  when reason.trim().isNotEmpty)
                Text(
                  'Reason for revision: $reason',
                  key: const Key('review_revision_reason'),
                ),
              if (plan['reviewed_by_name'] case final String reviewer
                  when approved || status == AssignedClientPlanStatus.published)
                Text(
                  'Approved by $reviewer'
                  '${_localDate(plan['reviewed_at'])}',
                ),
              if (plan['description'] case final String description
                  when description.trim().isNotEmpty)
                Text(description),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _AllergiesCard(allergies: review.allergies),
        const SizedBox(height: 16),
        _AcknowledgementCard(warnings: review.acknowledgedWarnings),
        const SizedBox(height: 20),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        if (canPublish)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.end,
            children: [
              if (submitted)
                OutlinedButton.icon(
                  key: const Key('return_plan'),
                  onPressed: _saving ? null : () => _act('return'),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('Return for changes'),
                ),
              FilledButton.icon(
                key: const Key('publish_plan'),
                onPressed: _saving || isAuthor ? null : () => _act('publish'),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(
                  _saving
                      ? 'Saving…'
                      : approved
                      ? 'Publish plan'
                      : 'Approve and publish',
                ),
              ),
            ],
          ),
        if (canPublish && isAuthor)
          const Text('A different staff member must publish this plan.'),
        const SizedBox(height: 16),
        Text('Plan days', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        ..._planDays(context, plan),
        const SizedBox(height: 16),
        PlanCommentsSection(planId: widget.planId),
      ],
    );
  }

  List<Widget> _planDays(BuildContext context, Map<String, dynamic> plan) {
    if (named.DietPlanDay.isCatalogueDays(plan['days'])) {
      final days = named.DietPlanDay.readList(plan['days']);
      return [
        DietPlanDaysView(
          showFoodSource: true,
          days: [
            ...days,
            for (var index = days.length; index < DietPlanDay.count; index++)
              const named.DietPlanDay(meals: []),
          ],
        ),
      ];
    }
    if (plan['food_items'] != null) {
      return [
        DietPlanPortions(
          foods: nutrition.DietPlanFood.readList(plan['food_items']),
          showEmptyDays: true,
        ),
      ];
    }
    final theme = Theme.of(context);
    final days = <int, List<DietPlanMeal>>{
      if (plan['days'] is List)
        for (final day in DietPlanDay.fromJson(plan['days']))
          day.number: day.meals,
    };
    final legacyDays = dietPlanDaySummaries(plan);
    return [
      const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text('This plan has no saved nutrition totals.'),
      ),
      for (var day = 1; day <= DietPlanDay.count; day++)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text('Day $day', style: theme.textTheme.titleMedium),
                if (legacyDays[day] case final schedule?)
                  Text(schedule)
                else if (days[day] case final meals? when meals.isNotEmpty)
                  for (final meal in meals) ...[
                    Text(meal.type.label, style: theme.textTheme.titleSmall),
                    DietPlanMealDetails(meal: meal),
                  ]
                else
                  const Text('No meals on this day.'),
              ],
            ),
          ),
        ),
    ];
  }

  String _localDate(Object? value) {
    final date = value is String ? DateTime.tryParse(value) : null;
    return date == null
        ? ''
        : ' · ${DateFormat.yMMMd().add_jm().format(date.toLocal())}';
  }
}

class _AllergiesCard extends StatelessWidget {
  const _AllergiesCard({required this.allergies});

  final List<String> allergies;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text('Client allergies', style: theme.textTheme.titleMedium),
          if (allergies.isEmpty)
            const Text('None recorded')
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final allergy in allergies)
                  StatusChip(label: allergy, tone: FitTone.warning),
              ],
            ),
        ],
      ),
    );
  }
}

class _AcknowledgementCard extends StatelessWidget {
  const _AcknowledgementCard({required this.warnings});

  final List<AcknowledgedPlanWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text('Acknowledged warnings', style: theme.textTheme.titleMedium),
          if (warnings.isEmpty)
            Text(
              'No food warnings were acknowledged for this plan.',
              key: const Key('plan_review_no_warnings'),
            )
          else
            for (final warning in warnings)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      '${warning.location} · ${warning.food}',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(warning.conflict),
                    if (warning.reason.isNotEmpty)
                      Text('Reason: ${warning.reason}'),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _ReturnPlanDialog extends StatefulWidget {
  const _ReturnPlanDialog();

  @override
  State<_ReturnPlanDialog> createState() => _ReturnPlanDialogState();
}

class _ReturnPlanDialogState extends State<_ReturnPlanDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _reason.text.trim();
    return AlertDialog(
      title: const Text('Return plan for changes'),
      content: TextField(
        key: const Key('return_plan_reason'),
        controller: _reason,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        maxLength: 500,
        decoration: const InputDecoration(
          labelText: 'Reason (required)',
          hintText: 'Explain what the dietitian needs to correct.',
        ),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_return_plan'),
          onPressed: text.isEmpty ? null : () => Navigator.pop(context, text),
          child: const Text('Return plan'),
        ),
      ],
    );
  }
}
