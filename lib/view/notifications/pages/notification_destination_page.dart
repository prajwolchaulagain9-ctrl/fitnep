import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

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
import '../../../widgets/loading_message.dart';
import 'plan_comparison_page.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/top_back_button.dart';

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
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          version == null
              ? _pageTitle
              : 'Version $version${_isPreviousVersion ? ' – Historical Plan' : ''}',
        ),
        actions: [
          if (version == null && canManagePlanVersions)
            TextButton.icon(
              label: const Text('Version History'),
              icon: const Icon(Icons.history),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PlanHistoryPage(planId: referenceId),
                ),
              ),
            ),
          const TopBackButton(),
        ],
      ),
      bottomNavigationBar:
          version != null &&
              _isPreviousVersion &&
              canManagePlanVersions &&
              !state.requireValue.usesStructuredPlan
          ? _RestorePlanVersionButton(planId: referenceId, version: version)
          : null,
      body: SafeArea(
        top: false,
        child: state.when(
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
            onOpenIntake: type == NotificationType.assignment
                ? () => context.pushNamed(
                    AppRoutes.dietitianClientIntakeName,
                    pathParameters: {'id': referenceId},
                  )
                : null,
            onOpenRecords: type == NotificationType.assignment
                ? () => context.pushNamed(
                    AppRoutes.assignedClientRecordsName,
                    pathParameters: {'id': referenceId},
                    extra: record.title,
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
          loading: () => LoadingMessage(message: 'Loading $_recordLabel...'),
        ),
      ),
    );
  }

  String get _pageTitle => switch (type) {
    NotificationType.dietPlan => 'Diet Plan Details',
    NotificationType.message => 'Messages',
    NotificationType.task => 'Task Details',
    NotificationType.payment => 'Payment Details',
    NotificationType.assignment => 'Assigned Client',
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.other => 'Details',
  };

  String get _recordLabel => switch (type) {
    NotificationType.dietPlan => 'diet plan',
    NotificationType.message => 'conversation',
    NotificationType.task => 'task',
    NotificationType.payment => 'payment',
    NotificationType.assignment => 'assigned client',
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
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
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.restore),
          label: Text(
            _restoring
                ? 'Restoring Version ${widget.version}…'
                : 'Restore as New Version',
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Restore Version $version?'),
        scrollable: true,
        content: Text(
          'Are you sure you want to restore Version $version? This will create '
          'a new version using the selected version’s data and replace the '
          'working copy with a draft. Existing versions and the published '
          'plan will remain unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm Restore'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _restoring) return;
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored Version $version as Version $restoredVersion.',
          ),
        ),
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _restoring = false);
      ref.invalidate(_workingPlanProvider);
      ref.invalidate(_planHistoryProvider(widget.planId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is AuthorizationFailure ? error.toString() : 'Could not confirm the restore. Check Version History before trying again.',
          ),
        ),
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
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Plan Version History'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        child: ref
            .watch(provider)
            .when(
              loading: () =>
                  const LoadingMessage(message: 'Loading plan versions...'),
              error: (error, _) => _DestinationErrorView(
                error: error,
                onRetry: () => ref.invalidate(provider),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              data: (versions) => versions.isEmpty
                  ? const Center(
                      child: Text('No submitted or published versions yet.'),
                    )
                  : ListView(
                      key: ValueKey(
                        'plan_history_${versions.length}_${versions.first['version']}',
                      ),
                      children: [
                        if (versions.length >= 2)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _compareVersions(context, versions),
                              icon: const Icon(Icons.compare_arrows),
                              label: const Text('Compare versions'),
                            ),
                          ),
                        for (final (index, entry) in versions.indexed)
                          _versionTile(context, entry, isCurrent: index == 0),
                        _RevisionActivityTimeline(versions: versions),
                      ],
                    ),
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

  Widget _versionTile(
    BuildContext context,
    Map<String, dynamic> entry, {
    required bool isCurrent,
  }) {
    final version = entry['version'] as int;
    final status = AssignedClientPlanStatus.fromApi(entry['status']);
    final savedAt = dietPlanVersionSavedAt(entry);
    final dateLabel = savedAt == null
        ? 'Date not recorded'
        : DateFormat.yMMMMd().add_jm().format(savedAt.toLocal());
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
    return ListTile(
      title: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Version $version'),
          Badge(label: Text(isCurrent ? 'Current' : 'Previous version')),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                if (decisionAt != null)
                  DateFormat.yMMMMd().add_jm().format(decisionAt.toLocal()),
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
  return date == null
      ? 'Date not recorded'
      : DateFormat.yMMMMd().add_jm().format(date.toLocal());
}

class _RevisionActivityTimeline extends StatelessWidget {
  const _RevisionActivityTimeline({required this.versions});

  final List<Map<String, dynamic>> versions;

  @override
  Widget build(BuildContext context) {
    if (versions.isEmpty) return const SizedBox.shrink();
    final entries = [...versions]..sort(_compareVersionActivity);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 24),
          Text('Revision activity', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Audit history from oldest to newest.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          for (final entry in entries) ...[
            _RevisionActivityCard(entry: entry),
            const SizedBox(height: 10),
          ],
        ],
      ),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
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
  final VoidCallback? onOpenIntake;
  final VoidCallback? onOpenRecords;

  const _RecordView({
    required this.type,
    required this.record,
    required this.versionLabel,
    required this.onRefresh,
    required this.review,
    required this.onOpenIntake,
    required this.onOpenRecords,
  });

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: Theme.of(context).colorScheme.primary,
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (review case final review?) ...[
            review,
            const SizedBox(height: 16),
          ],
          if (versionLabel != null || record.readOnly) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('Read only'),
                subtitle: Text(
                  versionLabel != null
                      ? '$versionLabel\nEditing and deletion are disabled.'
                      : 'This plan cannot be edited while it is under review.',
                ),
                isThreeLine: versionLabel != null,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (onOpenRecords != null) ...[
            FilledButton.icon(
              onPressed: onOpenRecords,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Records and diet plans'),
            ),
            const SizedBox(height: 16),
          ],
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(icon: _icon, tone: _tone, size: 52),
                const SizedBox(height: 18),
                Text(
                  record.title,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(height: 1.3),
                ),
                if (record.description != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    record.description!,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(height: 1.5),
                  ),
                ],
                if (record.catalogueDays.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  DietPlanDaysView(days: record.catalogueDays),
                ] else if (record.planFoods.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  DietPlanPortions(foods: record.planFoods),
                ],
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Reference: ${record.id}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (onOpenIntake != null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onOpenIntake,
              icon: const Icon(Icons.assignment_outlined),
              label: const Text('Open full intake form'),
            ),
          ],
          if (onOpenRecords != null)
            OutlinedButton.icon(
              onPressed: onOpenRecords,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Open records and diet plans'),
            ),
          if (record.planDays.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Meal schedule',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            DietPlanSchedule(
              days: record.planDays,
              // Reviewers see accepted food warnings before they decide.
              showAcknowledgements: review != null,
            ),
          ],
          if (record.fields.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('Details', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Column(
                children: [
                  for (
                    var index = 0;
                    index < record.fields.length;
                    index++
                  ) ...[
                    _DetailRow(field: record.fields[index]),
                    if (index < record.fields.length - 1)
                      const Divider(indent: 16, endIndent: 16),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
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
    NotificationType.other => FitTone.brand,
  };
}

class _DetailRow extends StatelessWidget {
  final NotificationDestinationField field;

  const _DetailRow({required this.field});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              field.label,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              field.value,
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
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

    final title = _title(destinationError?.failure);
    final icon = _icon(destinationError?.failure);
    final message = friendlyErrorMessage(error, action: 'open this item');
    if (canRetry) {
      return FitErrorState(
        icon: icon,
        title: title,
        message: message,
        onRetry: onRetry,
      );
    }
    return FitEmptyState(
      icon: icon,
      title: title,
      message: message,
      action: OutlinedButton.icon(
        onPressed: onBack,
        icon: const Icon(Icons.arrow_back_rounded, size: 18),
        label: const Text('Go back'),
      ),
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
