import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../repo/follow_ups.dart';
import '../widgets/ui/fitnep_ui.dart';
import 'follow_up_style.dart';
import 'routes/route_access_gate.dart';

class FollowUpDashboard extends ConsumerStatefulWidget {
  const FollowUpDashboard({this.showWhenEmpty = true, super.key});

  /// False leaves the panel out once it is known that nothing is open.
  final bool showWhenEmpty;

  @override
  ConsumerState<FollowUpDashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<FollowUpDashboard> {
  bool _expanded = false;
  static const _preview = 3;
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        ref.invalidate(followUpsProvider);
      }
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  Future<void> complete(String uid, String id) async {
    final confirmed = await confirmAction(
      context,
      title: 'Mark follow-up complete?',
      message: 'Your name and the completion time will be recorded.',
      confirmLabel: 'Complete',
    );
    if (!mounted || !confirmed) return;
    try {
      await ref.read(followUpRepositoryProvider(uid)).complete(id);
      if (mounted) ref.invalidate(followUpsProvider(uid));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showMessage(
          'Could not complete follow-up. Refresh and try again.',
          tone: FitTone.danger,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(routeSessionProvider).value?.uid;
    if (uid == null) return const SizedBox.shrink();
    final tasks = ref.watch(followUpsProvider(uid));
    if (!widget.showWhenEmpty &&
        !tasks.hasError &&
        tasks.value?.isEmpty == true) {
      return const SizedBox.shrink();
    }
    final now = DateTime.now();
    // Work this person delegated stays in the list, but only what they can
    // complete themselves counts as their overdue work.
    final overdue =
        tasks.value
            ?.where(
              (task) =>
                  task['can_complete'] == true &&
                  DateTime.parse(task['due_at'] as String).isBefore(now),
            )
            .length ??
        0;
    final theme = Theme.of(context);
    final style = FollowUpStyle(context);
    return FitCard(
      margin: const EdgeInsets.only(top: AppSpacing.xl),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.followUpPanel,
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          ListTile(
            leading: IconBadge(
              icon: LucideIcons.listChecks,
              tone: FitTone.review,
              size: AppSizes.badgeSmall,
            ),
            title: Text(
              'Client follow-ups',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            trailing: IconButton(
              tooltip: 'Refresh follow-ups',
              onPressed: () => ref.invalidate(followUpsProvider(uid)),
              icon: Icon(LucideIcons.refreshCw, size: 20),
            ),
            subtitle: overdue > 0
                ? Text(
                    '$overdue overdue',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: style.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          tasks.when(
            loading: () => const FitSpinner(
              size: AppSpacing.xl,
              semanticsLabel: 'Loading follow-ups',
            ),
            error: (_, stack) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FitInlineError(
                message: 'Could not load follow-ups.',
                retryKey: const Key('follow_ups_retry'),
                onRetry: () => ref.invalidate(followUpsProvider(uid)),
              ),
            ),
            data: (items) => items.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.circleCheck,
                          color: style.success,
                          size: 20,
                        ),
                        const SizedBox(width: AppSpacing.compactInset),
                        Expanded(
                          child: Text(
                            'No open follow-ups',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      for (final task
                          in _expanded ? items : items.take(_preview)) ...[
                        if (task != items.first)
                          const Divider(height: 24, indent: 16, endIndent: 16),
                        FollowUpTile(
                          key: ValueKey(task['id']),
                          task: task,
                          onComplete: () => complete(uid, task['id'] as String),
                        ),
                      ],
                      if (items.length > _preview)
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _expanded = !_expanded),
                          icon: Icon(
                            _expanded
                                ? LucideIcons.chevronUp
                                : LucideIcons.chevronDown,
                          ),
                          label: Text(
                            _expanded
                                ? 'Show fewer'
                                : 'View all ${items.length} follow-ups',
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class FollowUpTile extends StatelessWidget {
  const FollowUpTile({required this.task, required this.onComplete, super.key});
  final FollowUpData task;
  final VoidCallback onComplete;
  @override
  Widget build(BuildContext context) {
    final due = DateTime.parse(task['due_at'] as String).toLocal();
    final now = DateTime.now();
    final lateTask = due.isBefore(now);
    final today = DateUtils.isSameDay(due, now);
    final style = FollowUpStyle(context);
    final text = style.theme.textTheme;
    final urgency = fitToneColors(
      context,
      lateTask
          ? FitTone.danger
          : today
          ? FitTone.warning
          : FitTone.review,
    );
    final status = lateTask
        ? 'Overdue'
        : today
        ? 'Due today'
        : 'Due';
    final allowed = task['can_complete'] == true;
    final colors = Theme.of(context).colorScheme;
    final label = task['queue'] == 'staff'
        ? 'Staff shift queue'
        : allowed
        ? 'Assigned to you'
        : 'Delegated';
    return Slidable(
      enabled: allowed,
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        children: [
          SlidableAction(
            onPressed: (_) => onComplete(),
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
            icon: Icons.done,
            label: 'Complete',
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task['client_name'] as String,
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            task['queue'] == 'staff'
                                ? LucideIcons.users
                                : LucideIcons.user,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              label,
                              style: text.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (allowed)
                  IconButton.filledTonal(
                    tooltip: 'Complete follow-up',
                    onPressed: onComplete,
                    style: IconButton.styleFrom(
                      backgroundColor: style.wash(style.success, .14),
                      foregroundColor: style.success,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.field,
                      ),
                    ),
                    icon: Icon(LucideIcons.check),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.compactInset),
            Text(task['description'] as String, style: text.bodyLarge),
            const SizedBox(height: 12),
            Wrap(
              spacing: AppSpacing.compactInset,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.statusHorizontal,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: urgency.background,
                    borderRadius: AppRadius.followUpStatus,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        lateTask ? LucideIcons.circleAlert : LucideIcons.clock,
                        size: 16,
                        color: urgency.foreground,
                      ),
                      const SizedBox(width: AppSpacing.compactVertical),
                      Flexible(
                        child: Text(
                          '$status · ${timeago.format(due, allowFromNow: true)}',
                          style: text.labelMedium?.copyWith(
                            color: urgency.foreground,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  DateFormat.yMMMd().add_jm().format(due),
                  style: text.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
