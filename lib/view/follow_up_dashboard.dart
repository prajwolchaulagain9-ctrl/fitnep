import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:intl/intl.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../repo/follow_ups.dart';
import 'routes/route_access_gate.dart';

class FollowUpDashboard extends ConsumerStatefulWidget {
  const FollowUpDashboard({super.key});
  @override
  ConsumerState<FollowUpDashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<FollowUpDashboard> {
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark follow-up complete?'),
        content: const Text(
          'Your name and the completion time will be recorded.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Complete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await ref.read(followUpRepositoryProvider(uid)).complete(id);
      if (mounted) ref.invalidate(followUpsProvider(uid));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not complete follow-up. Refresh and try again.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(routeSessionProvider).value?.uid;
    if (uid == null) return const SizedBox.shrink();
    final tasks = ref.watch(followUpsProvider(uid));
    final theme = Theme.of(context);
    return Card(
      child: Column(
        children: [
          ListTile(
            title: Text(
              'Client follow-ups',
              style: theme.textTheme.titleMedium,
            ),
            trailing: IconButton(
              tooltip: 'Refresh follow-ups',
              onPressed: () => ref.invalidate(followUpsProvider(uid)),
              icon: const Icon(Icons.refresh),
            ),
          ),
          tasks.when(
            loading: () =>
                SpinKitThreeBounce(color: theme.colorScheme.primary, size: 22),
            error: (_, stack) =>
                const Text('Could not load follow-ups. Tap refresh to retry.'),
            data: (items) => items.isEmpty
                ? const Text('No open follow-ups')
                : Column(
                    children: [
                      for (final task in items)
                        FollowUpTile(
                          key: ValueKey(task['id']),
                          task: task,
                          onComplete: () => complete(uid, task['id'] as String),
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
    final lateTask = due.isBefore(DateTime.now());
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
      child: ListTile(
        title: Text(task['client_name'] as String),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(task['description'] as String),
            Text(label),
            Text(
              '${lateTask ? "Overdue" : "Due"} · ${DateFormat.yMMMd().add_jm().format(due)}\n${timeago.format(due, allowFromNow: true)}',
              style: TextStyle(
                color: lateTask ? colors.error : colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        trailing: allowed
            ? IconButton(
                tooltip: 'Complete follow-up',
                icon: const Icon(Icons.check_circle_outline),
                onPressed: onComplete,
              )
            : null,
      ),
    );
  }
}
