import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/assigned_client.dart';
import '../../../model/notifications/notification_destination_record_model.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/authorization/diet_plan_versions.dart';
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart';
import '../../../repo/notifications/notification_destination_remote_datasource.dart';
import '../../../model/notifications/notification_destination_record.dart';
import '../../../model/notifications/notification_entity.dart';
import '../../../viewmodel/notifications/notification_destination_controller.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/formats.dart';
import 'plan_comparison_page.dart';

final _planHistoryProvider = FutureProvider.autoDispose.family((
  ref,
  String planId,
) {
  return ref
      .watch(authorizationRepositoryProvider)
      .all(dietPlanVersionsPath(planId), 'versions');
});

final _planVersionProvider = FutureProvider.autoDispose
    .family<NotificationDestinationRecord, ({String planId, int version})>((
      ref,
      request,
    ) async {
      final snapshot = await fetchDietPlanVersion(
        ref.watch(authorizationRepositoryProvider),
        request.planId,
        request.version,
      );
      return NotificationDestinationRecordModel.fromJson(
        snapshot,
        type: NotificationType.dietPlan,
        referenceId: request.planId,
      );
    });

class NotificationDestinationPage extends ConsumerWidget {
  final NotificationType type;
  final String referenceId;
  final int? _version;
  final bool _isPreviousVersion;

  const NotificationDestinationPage({
    super.key,
    required this.type,
    required this.referenceId,
  }) : _version = null,
       _isPreviousVersion = false;

  const NotificationDestinationPage._planVersion(
    this.referenceId,
    this._version, {
    required bool isPreviousVersion,
  }) : type = NotificationType.dietPlan,
       // ignore: prefer_initializing_formals
       _isPreviousVersion = isPreviousVersion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = _version;
    final provider = version == null
        ? notificationDestinationProvider(
            NotificationDestinationRequest(
              type: type,
              referenceId: referenceId,
            ),
          )
        : _planVersionProvider((planId: referenceId, version: version));
    final state = ref.watch(provider);
    final canManagePlanVersions =
        type == NotificationType.dietPlan &&
        state.hasValue &&
        ref.watch(routeSessionProvider).value?.role == FitNepRole.dietitian;
    final reviewsPlans =
        type == NotificationType.dietPlan &&
        version == null &&
        ref.watch(routeSessionProvider).value?.role == FitNepRole.staff;

    return Scaffold(
      appBar: FitAppBar(
        title: version == null
            ? _pageTitle
            : 'Version $version${_isPreviousVersion ? ' – Historical plan' : ''}',
        actions: [
          if (version == null && canManagePlanVersions)
            TextButton.icon(
              label: const Text('Version history'),
              icon: const Icon(Icons.history_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PlanHistoryPage(planId: referenceId),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar:
          version != null &&
              _isPreviousVersion &&
              canManagePlanVersions &&
              !state.requireValue.usesStructuredPlan
          ? _RestorePlanVersionButton(planId: referenceId, version: version)
          : null,
      body: state.when(
        data: (record) => _RecordView(
          type: type,
          record: record,
          versionLabel: version == null
              ? null
              : _isPreviousVersion
              ? 'Previous version'
              : 'Current version',
          review: reviewsPlans
              ? _PlanReview(
                  record: record,
                  onReviewed: () => ref.invalidate(provider),
                )
              : null,
          onRefresh: () async {
            ref.invalidate(provider);
            await ref.read(provider.future);
          },
        ),
        error: (error, _) => _DestinationErrorView(
          error: error,
          onRetry: () => ref.invalidate(provider),
          onBack: () => Navigator.of(context).maybePop(),
        ),
        loading: () => FitLoadingState(label: 'Loading $_recordLabel...'),
      ),
    );
  }

  String get _pageTitle => switch (type) {
    NotificationType.dietPlan => 'Diet plan details',
    NotificationType.message => 'Messages',
    NotificationType.task => 'Task details',
    NotificationType.payment => 'Payment details',
    // An assignment opens the dietitian's client page.
    NotificationType.assignment ||
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => 'Details',
  };

  String get _recordLabel => switch (type) {
    NotificationType.dietPlan => 'diet plan',
    NotificationType.message => 'conversation',
    NotificationType.task => 'task',
    NotificationType.payment => 'payment',
    NotificationType.assignment ||
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => 'record',
  };
}

/// Takes staff from a plan's details to the screen where they decide on it.
class _PlanReview extends StatefulWidget {
  const _PlanReview({required this.record, required this.onReviewed});

  final NotificationDestinationRecord record;
  final VoidCallback onReviewed;

  @override
  State<_PlanReview> createState() => _PlanReviewState();
}

class _PlanReviewState extends State<_PlanReview> {
  bool _opening = false;

  Future<void> _open(String clientId) async {
    // Repeated taps must not stack several review screens.
    if (_opening) return;
    _opening = true;
    try {
      await context.pushNamed<void>(
        AppRoutes.assignedClientRecordsName,
        pathParameters: {'id': clientId},
        queryParameters: {AppRoutes.reviewPlanQuery: widget.record.id},
      );
    } finally {
      _opening = false;
    }
    if (mounted) widget.onReviewed();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.record.planStatus;
    final clientId = widget.record.planClientId;
    final waiting =
        status == AssignedClientPlanStatus.submitted ||
        status == AssignedClientPlanStatus.approved;
    if (waiting && clientId != null) {
      return FilledButton.icon(
        key: const Key('review_plan_button'),
        onPressed: () => _open(clientId),
        icon: const Icon(Icons.fact_check_outlined),
        label: const Text('Review this plan'),
      );
    }
    return FitCard(
      key: const Key('review_plan_unavailable'),
      child: Text(
        waiting
            ? 'To review this plan, open the client from your Clients tab.'
            : 'This plan is not waiting for review.',
      ),
    );
  }
}

class _RestorePlanVersionButton extends ConsumerStatefulWidget {
  const _RestorePlanVersionButton({
    required this.planId,
    required this.version,
  });

  final String planId;
  final int version;

  @override
  ConsumerState<_RestorePlanVersionButton> createState() =>
      _RestorePlanVersionButtonState();
}

class _RestorePlanVersionButtonState
    extends ConsumerState<_RestorePlanVersionButton> {
  bool _restoring = false;

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(_workingPlanProvider).value;
    final revision = current?.revision;
    if (current == null ||
        current.readOnly ||
        current.usesStructuredPlan ||
        revision == null) {
      return const SizedBox.shrink();
    }

    return PopScope(
      canPop: !_restoring,
      child: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton.icon(
          onPressed: _restoring ? null : () => _confirmRestore(revision),
          icon: _restoring
              ? const FitSpinner()
              : const Icon(Icons.restore_rounded),
          label: Text(
            _restoring
                ? 'Restoring Version ${widget.version}…'
                : 'Restore as new version',
          ),
        ),
      ),
    );
  }

  FutureProvider<NotificationDestinationRecord> get _workingPlanProvider =>
      notificationDestinationProvider(
        NotificationDestinationRequest(
          type: NotificationType.dietPlan,
          referenceId: widget.planId,
        ),
      );

  Future<void> _confirmRestore(int revision) async {
    final version = widget.version;
    final confirmed = await confirmAction(
      context,
      title: 'Restore Version $version?',
      message:
          'Are you sure you want to restore Version $version? This will create '
          'a new version using the selected version’s data and replace the '
          'working copy with a draft. Existing versions and the published '
          'plan will remain unchanged.',
      confirmLabel: 'Confirm restore',
    );
    if (!mounted || !confirmed || _restoring) return;
    setState(() => _restoring = true);
    try {
      final restoredVersion = await restoreDietPlanVersion(
        ref.read(authorizationRepositoryProvider),
        widget.planId,
        version,
        revision,
      );
      if (!mounted) return;
      ref.invalidate(_workingPlanProvider);
      ref.invalidate(_planHistoryProvider(widget.planId));
      ScaffoldMessenger.of(context).showMessage(
        'Restored Version $version as Version $restoredVersion.',
        tone: FitTone.success,
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _restoring = false);
      ref.invalidate(_workingPlanProvider);
      ref.invalidate(_planHistoryProvider(widget.planId));
      ScaffoldMessenger.of(context).showMessage(
        error is AuthorizationFailure
            ? error.message
            : 'Could not confirm the restore. Check Version history before '
                  'trying again.',
        tone: FitTone.danger,
      );
    }
  }
}

class _PlanHistoryPage extends ConsumerWidget {
  const _PlanHistoryPage({required this.planId});

  final String planId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _planHistoryProvider(planId);
    return Scaffold(
      appBar: const FitAppBar(title: 'Plan version history'),
      body: ref
          .watch(provider)
          .when(
            loading: () =>
                const FitLoadingState(label: 'Loading plan versions...'),
            error: (error, _) => _DestinationErrorView(
              error: error,
              onRetry: () => ref.invalidate(provider),
              onBack: () => Navigator.of(context).maybePop(),
            ),
            data: (versions) => versions.isEmpty
                ? const FitEmptyState(
                    icon: Icons.history_rounded,
                    title: 'No submitted or published versions yet.',
                  )
                : FitPageList(
                    listKey: ValueKey(
                      'plan_history_${versions.length}_${versions.first['version']}',
                    ),
                    children: [
                      if (versions.length >= 2) ...[
                        OutlinedButton.icon(
                          onPressed: () => _compareVersions(context, versions),
                          icon: const Icon(Icons.compare_arrows_rounded),
                          label: const Text('Compare versions'),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      FitCardColumn(
                        children: [
                          for (final (index, entry) in versions.indexed)
                            _versionCard(context, entry, isCurrent: index == 0),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.section),
                      _RevisionActivityTimeline(versions: versions),
                    ],
                  ),
          ),
    );
  }

  Future<void> _compareVersions(
    BuildContext context,
    List<Map<String, dynamic>> versions,
  ) async {
    final numbers =
        versions.map((entry) => entry['version'] as int).toSet().toList()
          ..sort((first, second) => second.compareTo(first));
    if (numbers.length < 2) return;
    var older = numbers[1];
    var newer = numbers.first;
    DropdownMenuItem<int> option(int version) =>
        DropdownMenuItem(value: version, child: Text('Version $version'));
    final selected = await showDialog<({int older, int newer})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Compare versions'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: older,
                decoration: const InputDecoration(labelText: 'Older version'),
                items: numbers.skip(1).map(option).toList(),
                onChanged: (version) => setDialogState(() {
                  older = version!;
                  if (newer <= older) newer = numbers.first;
                }),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: ValueKey(older),
                initialValue: newer,
                decoration: const InputDecoration(labelText: 'Newer version'),
                items: numbers
                    .where((version) => version > older)
                    .map(option)
                    .toList(),
                onChanged: (version) => setDialogState(() => newer = version!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, (older: older, newer: newer)),
              child: const Text('Compare'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || selected == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanComparisonPage(
          planId: planId,
          older: selected.older,
          newer: selected.newer,
        ),
      ),
    );
  }

  Widget _versionCard(
    BuildContext context,
    Map<String, dynamic> entry, {
    required bool isCurrent,
  }) {
    final version = entry['version'] as int;
    final status = AssignedClientPlanStatus.fromApi(entry['status']);
    final savedAt = dietPlanVersionSavedAt(entry);
    final dateLabel = savedAt == null
        ? 'Date not recorded'
        : formatDateTime(savedAt.toLocal());
    final name = entry['saved_by_name'] as String?;
    final sourceVersion = entry['restored_from_version'];
    final revisedFrom = entry['previous_version'];
    final action = sourceVersion is int
        ? 'Restored'
        : version == 1
        ? 'Created'
        : 'Updated';
    final attribution = name == null
        ? 'Dietitian not recorded'
        : '$action by $name';
    final review = entry['review'] as Map?;
    final decision = switch (review?['status']) {
      'returned' => 'Returned for changes',
      'approved' => 'Approved',
      _ => null,
    };
    final reviewer = review?['decided_by_name'] as String?;
    final decisionAt = DateTime.tryParse(
      review?['decided_at'] as String? ?? '',
    );
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xxs,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Version $version',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              StatusChip(
                label: isCurrent ? 'Current' : 'Previous version',
                tone: isCurrent ? FitTone.brand : FitTone.neutral,
              ),
            ],
          ),
          Text('$dateLabel · $attribution'),
          Text('${status.label} · Read only'),
          if (entry['saved_by_id'] case final String id
              when id.trim().isNotEmpty)
            Text('Dietitian ID: ${id.trim()}'),
          if (entry['submission'] case final Map submission) ...[
            if (submission['submission_id'] case final String id
                when id.trim().isNotEmpty)
              Text('Submission ID: ${id.trim()}'),
            if (submission['submitted_at'] case final String submittedAt
                when submittedAt.trim().isNotEmpty)
              Text('Submitted: ${_auditDateLabel(submittedAt)}'),
          ],
          if (decision != null) ...[
            Text(
              [
                reviewer == null ? decision : '$decision by $reviewer',
                if (decisionAt != null) formatDateTime(decisionAt.toLocal()),
              ].join(' · '),
            ),
            if (review?['decided_by_id'] case final String id
                when id.trim().isNotEmpty)
              Text('Reviewer ID: ${id.trim()}'),
            if ((review?['comments'] ?? review?['reason'])
                case final String comment when comment.trim().isNotEmpty)
              Text(comment.trim()),
          ],
          if (entry['revision_reason'] case final String reason
              when reason.trim().isNotEmpty)
            Text(
              'Reason for revision: $reason',
              key: ValueKey('version_revision_reason_$version'),
            ),
          if (sourceVersion is int)
            Text('Restored from Version $sourceVersion'),
          if (revisedFrom is int) Text('Revised from Version $revisedFrom'),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NotificationDestinationPage._planVersion(
                  planId,
                  version,
                  isPreviousVersion: !isCurrent,
                ),
              ),
            ),
            child: Text('View Version $version'),
          ),
        ],
      ),
    );
  }
}

String _auditDateLabel(Object? value) {
  final date = value is String ? DateTime.tryParse(value) : null;
  return date == null ? 'Date not recorded' : formatDateTime(date.toLocal());
}

class _RevisionActivityTimeline extends StatelessWidget {
  const _RevisionActivityTimeline({required this.versions});

  final List<Map<String, dynamic>> versions;

  @override
  Widget build(BuildContext context) {
    if (versions.isEmpty) return const SizedBox.shrink();
    final entries = [...versions]..sort(_compareVersionActivity);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Revision activity'),
        Text(
          'Audit history from oldest to newest.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.md),
        FitCardColumn(
          children: [
            for (final entry in entries) _RevisionActivityCard(entry: entry),
          ],
        ),
      ],
    );
  }
}

int _compareVersionActivity(
  Map<String, dynamic> first,
  Map<String, dynamic> second,
) {
  final firstDate = dietPlanVersionSavedAt(first);
  final secondDate = dietPlanVersionSavedAt(second);
  if (firstDate != null && secondDate != null) {
    final order = firstDate.compareTo(secondDate);
    if (order != 0) return order;
  } else if (firstDate != null) {
    return -1;
  } else if (secondDate != null) {
    return 1;
  }
  final firstVersion = first['version'];
  final secondVersion = second['version'];
  return (firstVersion is int ? firstVersion : 0).compareTo(
    secondVersion is int ? secondVersion : 0,
  );
}

class _RevisionActivityCard extends StatelessWidget {
  const _RevisionActivityCard({required this.entry});

  final Map<String, dynamic> entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final version = entry['version'];
    final previous = entry['previous_version'];
    final restoredFrom = entry['restored_from_version'];
    final statusValue = entry['status'];
    final status = statusValue is String
        ? AssignedClientPlanStatus.fromApi(statusValue)
        : null;
    final savedById = entry['saved_by_id'] ?? entry['dietitian_id'];
    final savedByName = entry['saved_by_name'] ?? entry['dietitian_name'];
    final revisionReason = entry['revision_reason'];
    final submission = entry['submission'];
    final review = entry['review'];
    final savedAt = dietPlanVersionSavedAt(entry);
    final lines = <String>[
      'Recorded at: ${_auditDateLabel(savedAt?.toIso8601String())}',
      if (status != null) 'Version status: ${status.label}',
      if (version is int) 'New version: Version $version',
      if (previous is int) 'Previous version: Version $previous',
      if (restoredFrom is int) 'Restored from: Version $restoredFrom',
      if (savedByName is String && savedByName.trim().isNotEmpty)
        'Dietitian name: ${savedByName.trim()}',
      if (savedById is String && savedById.trim().isNotEmpty)
        'Dietitian ID: ${savedById.trim()}',
      if (revisionReason is String && revisionReason.trim().isNotEmpty)
        'Revision reason: ${revisionReason.trim()}',
    ];
    if (submission is Map) {
      final submittedAt = submission['submitted_at'];
      final submissionId = submission['submission_id'];
      final previousStatus = submission['previous_status'];
      final dietitianName = submission['dietitian_name'];
      final dietitianId = submission['dietitian_id'];
      if (submittedAt is String && submittedAt.trim().isNotEmpty) {
        lines.add('Submitted at: ${_auditDateLabel(submittedAt)}');
      }
      if (submissionId is String && submissionId.trim().isNotEmpty) {
        lines.add('Submission ID: ${submissionId.trim()}');
      }
      if (previousStatus is String && previousStatus.trim().isNotEmpty) {
        lines.add(
          'Submitted from: ${AssignedClientPlanStatus.fromApi(previousStatus).label}',
        );
      }
      if (dietitianName is String && dietitianName.trim().isNotEmpty) {
        lines.add('Submitted by: ${dietitianName.trim()}');
      }
      if (dietitianId is String && dietitianId.trim().isNotEmpty) {
        lines.add('Submitted by ID: ${dietitianId.trim()}');
      }
    }
    if (review is Map) {
      final decision = switch (review['status']) {
        'returned' => 'Returned for changes',
        'approved' => 'Approved',
        _ => null,
      };
      final reviewerName = review['decided_by_name'];
      final reviewerId = review['decided_by_id'];
      final decidedAt = review['decided_at'];
      final comments = review['comments'] ?? review['reason'];
      if (decision != null) lines.add('Reviewer decision: $decision');
      if (reviewerName is String && reviewerName.trim().isNotEmpty) {
        lines.add('Reviewer name: ${reviewerName.trim()}');
      }
      if (reviewerId is String && reviewerId.trim().isNotEmpty) {
        lines.add('Reviewer ID: ${reviewerId.trim()}');
      }
      if (decidedAt is String && decidedAt.trim().isNotEmpty) {
        lines.add('Reviewer decided at: ${_auditDateLabel(decidedAt)}');
      }
      if (comments is String && comments.trim().isNotEmpty) {
        lines.add('Reviewer comments: ${comments.trim()}');
      }
    }
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xxs,
        children: [
          Text(
            version is int
                ? 'Revision to Version $version'
                : 'Revision activity',
            style: theme.textTheme.titleSmall,
          ),
          for (final line in lines)
            Text(line, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _RecordView extends StatelessWidget {
  final NotificationType type;
  final NotificationDestinationRecord record;
  final String? versionLabel;
  final Future<void> Function() onRefresh;
  final Widget? review;

  const _RecordView({
    required this.type,
    required this.record,
    required this.versionLabel,
    required this.onRefresh,
    required this.review,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitPageList(
      onRefresh: onRefresh,
      children: [
        if (review case final review?) ...[
          review,
          const SizedBox(height: AppSpacing.lg),
        ],
        if (versionLabel != null || record.readOnly) ...[
          FitNotice(
            icon: Icons.lock_outline_rounded,
            tone: FitTone.neutral,
            title: 'Read only',
            message: versionLabel != null
                ? '$versionLabel\nEditing and deletion are disabled.'
                : 'This plan cannot be edited while it is under review.',
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        FitCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: AppSpacing.md,
                children: [
                  IconBadge(icon: _icon, tone: _tone),
                  Expanded(
                    child: Text(
                      record.title,
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                ],
              ),
              if (record.description case final description?) ...[
                const SizedBox(height: AppSpacing.md),
                Text(description),
              ],
              if (record.catalogueDays.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                DietPlanDaysView(days: record.catalogueDays),
              ] else if (record.planFoods.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                DietPlanPortions(foods: record.planFoods),
              ],
              const SizedBox(height: AppSpacing.md),
              Text('Reference: ${record.id}', style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        if (record.planDays.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Meal schedule'),
          const SizedBox(height: AppSpacing.sm),
          DietPlanSchedule(
            days: record.planDays,
            // Reviewers see accepted food warnings before they decide.
            showAcknowledgements: review != null,
          ),
        ],
        if (record.fields.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.section),
          FitSection(
            title: 'Details',
            children: [
              for (final field in record.fields)
                FitDetailRow(label: field.label, value: field.value),
            ],
          ),
        ],
      ],
    );
  }

  IconData get _icon => switch (type) {
    NotificationType.dietPlan => Icons.restaurant_menu_rounded,
    NotificationType.message => Icons.forum_outlined,
    NotificationType.task => Icons.task_alt_rounded,
    NotificationType.payment => Icons.receipt_long_outlined,
    NotificationType.assignment => Icons.person_pin_outlined,
    NotificationType.consultation => Icons.event_available_rounded,
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => Icons.description_outlined,
  };

  FitTone get _tone => switch (type) {
    NotificationType.dietPlan => FitTone.success,
    NotificationType.message || NotificationType.consultation => FitTone.info,
    NotificationType.payment => FitTone.warning,
    NotificationType.task ||
    NotificationType.assignment ||
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => FitTone.brand,
  };
}

class _DestinationErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  const _DestinationErrorView({
    required this.error,
    required this.onRetry,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final destinationError = error is NotificationDestinationException
        ? error as NotificationDestinationException
        : null;
    final canRetry = destinationError?.canRetry ?? true;

    return FitErrorState(
      icon: _icon(destinationError?.failure),
      title: _title(destinationError?.failure),
      message: friendlyErrorMessage(error, action: 'open this item'),
      onRetry: canRetry ? onRetry : null,
      onBack: canRetry ? null : onBack,
    );
  }

  String _title(NotificationDestinationFailure? failure) => switch (failure) {
    NotificationDestinationFailure.notFound => 'Record not found',
    NotificationDestinationFailure.forbidden => 'Access denied',
    NotificationDestinationFailure.unauthorized => 'Session expired',
    NotificationDestinationFailure.invalidReference => 'Invalid notification',
    _ => 'Could not load details',
  };

  IconData _icon(NotificationDestinationFailure? failure) => switch (failure) {
    NotificationDestinationFailure.notFound => Icons.search_off_rounded,
    NotificationDestinationFailure.forbidden => Icons.lock_outline_rounded,
    NotificationDestinationFailure.unauthorized => Icons.login_rounded,
    NotificationDestinationFailure.network => Icons.wifi_off_rounded,
    _ => Icons.error_outline_rounded,
  };
}
