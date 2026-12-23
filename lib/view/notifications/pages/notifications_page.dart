import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/notifications/notification_entity.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/notifications/notification_navigation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/notification_tile.dart';

class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({this.isCustomer = false, super.key});

  final bool isCustomer;

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshHistory);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshHistory());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _refreshHistory() {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    final state = ref.read(notificationControllerProvider);
    if (!state.isLoading) {
      unawaited(ref.read(notificationControllerProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(notificationControllerProvider);
    final isMarkingAllAsRead = ref.watch(
      notificationMarkAllReadInProgressProvider,
    );
    final unreadCount = state.when<int?>(
      data: (notifications) =>
          notifications.where((notification) => !notification.isRead).length,
      error: (_, _) => null,
      loading: () => null,
    );

    return Scaffold(
      appBar: FitAppBar(
        title: 'Notifications',
        actions: [
          if (unreadCount != null)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.lg),
              child: Center(child: _UnreadCounter(count: unreadCount)),
            ),
        ],
      ),
      body: state.when(
        data: (notifications) {
          Future<void> refresh() =>
              ref.read(notificationControllerProvider.notifier).refresh();
          if (notifications.isEmpty) {
            return FitPageList(
              onRefresh: refresh,
              children: const [
                FitEmptyState(
                  icon: Icons.notifications_none_rounded,
                  title: 'No notifications yet',
                  message:
                      'Updates about diet plans, messages, tasks, and '
                      'payments will appear here.',
                ),
              ],
            );
          }

          final currentUnreadCount = notifications
              .where((notification) => !notification.isRead)
              .length;

          return Column(
            children: [
              if (currentUnreadCount > 0 || isMarkingAllAsRead)
                _MarkAllReadBar(
                  unreadCount: currentUnreadCount,
                  isLoading: isMarkingAllAsRead,
                  onPressed: () => _markAllAsRead(context, ref),
                ),
              Expanded(
                child: FitPageList.builder(
                  onRefresh: refresh,
                  itemCount: notifications.length,
                  itemBuilder: (context, index) {
                    final notification = notifications[index];
                    return NotificationTile(
                      notification: notification,
                      onTap: () =>
                          _openNotification(context, ref, notification),
                    );
                  },
                ),
              ),
            ],
          );
        },
        error: (error, _) => FitErrorState(
          icon: Icons.wifi_off_rounded,
          title: 'Could not load notifications',
          message: friendlyErrorMessage(
            error,
            action: 'load your notifications',
          ),
          onRetry: () =>
              ref.read(notificationControllerProvider.notifier).refresh(),
        ),
        loading: () => const FitLoadingState(label: 'Loading notifications...'),
      ),
    );
  }

  Future<void> _markAllAsRead(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(notificationControllerProvider.notifier).markAllAsRead();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showMessage(
          'All notifications marked as read.',
          tone: FitTone.success,
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showMessage(
          friendlyErrorMessage(error, action: 'mark notifications as read'),
          tone: FitTone.danger,
        );
      }
    }
  }

  void _openNotification(
    BuildContext context,
    WidgetRef ref,
    NotificationEntity notification,
  ) {
    late final NotificationNavigationTarget target;
    try {
      target = NotificationNavigationTarget.fromNotification(
        notification,
        isClient:
            widget.isCustomer ||
            ((notification.type == NotificationType.intake ||
                    notification.type ==
                        NotificationType.supportChatEscalation) &&
                ref.read(routeSessionProvider).value?.role ==
                    FitNepRole.client),
      );
    } on NotificationNavigationException catch (error) {
      ScaffoldMessenger.of(context)
          .showMessage(error.message, tone: FitTone.danger);
      return;
    }

    if (!notification.isRead) {
      unawaited(
        ref
            .read(notificationControllerProvider.notifier)
            .markAsRead(notification.id)
            .catchError((Object error) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showMessage(
                  friendlyErrorMessage(
                    error,
                    action: 'mark the notification as read',
                  ),
                  tone: FitTone.danger,
                );
              }
            }),
      );
    }

    if (target.location case final location?) {
      unawaited(context.push<void>(location));
    } else {
      unawaited(
        context.pushNamed<void>(
          target.routeName!,
          pathParameters: target.hasPathId
              ? {'id': target.referenceId}
              : const {},
        ),
      );
    }
  }
}

/// How many notifications are unread, with the button that marks them all.
class _MarkAllReadBar extends StatelessWidget {
  const _MarkAllReadBar({
    required this.unreadCount,
    required this.isLoading,
    required this.onPressed,
  });

  final int unreadCount;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitPageBody(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        // Wraps onto two lines on narrow screens with large text instead of
        // pushing the button off the screen.
        child: LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            width: constraints.maxWidth,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.sm,
              children: [
                Text(
                  '$unreadCount unread notification'
                  '${unreadCount == 1 ? '' : 's'}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                  child: TextButton.icon(
                    onPressed: isLoading ? null : onPressed,
                    icon: isLoading
                        ? const FitSpinner()
                        : const Icon(Icons.done_all_rounded),
                    label: Text(
                      isLoading ? 'Marking as read...' : 'Mark all as read',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnreadCounter extends StatelessWidget {
  const _UnreadCounter({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$count unread notifications',
    excludeSemantics: true,
    child: StatusChip(
      label: '$count unread',
      tone: count == 0 ? FitTone.neutral : FitTone.brand,
    ),
  );
}
