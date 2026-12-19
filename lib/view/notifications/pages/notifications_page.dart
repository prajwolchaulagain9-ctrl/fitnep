import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../routes/route_access_gate.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/notifications/notification_entity.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/notifications/notification_navigation.dart';
import '../widgets/notification_tile.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/top_back_button.dart';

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
    if (widget.isCustomer) {
      _lifecycle = AppLifecycleListener(onResume: _refreshHistory);
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshHistory());
    }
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
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          widget.isCustomer ? 'Notification History' : 'Notifications',
        ),
        actions: [
          if (unreadCount != null)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(child: _UnreadCounter(count: unreadCount)),
            ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: state.when(
          data: (notifications) {
            if (notifications.isEmpty) {
              return _RefreshableEmptyState(
                onRefresh: () =>
                    ref.read(notificationControllerProvider.notifier).refresh(),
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
                  child: RefreshIndicator(
                    color: Theme.of(context).colorScheme.primary,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .surfaceContainerLow,
                    onRefresh: () => ref
                        .read(notificationControllerProvider.notifier)
                        .refresh(),
                    child: ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        16,
                        12,
                        16,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      itemCount: notifications.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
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
          loading: () =>
              const FitLoadingState(label: 'Loading notifications...'),
        ),
      ),
    );
  }

  Future<void> _markAllAsRead(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(notificationControllerProvider.notifier).markAllAsRead();
      if (context.mounted) {
        _showMessage(
          context,
          'All notifications marked as read.',
          isError: false,
          isSuccess: true,
        );
      }
    } catch (error) {
      if (context.mounted) {
        _showMessage(
          context,
          friendlyErrorMessage(error, action: 'mark notifications as read'),
          isError: true,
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
            (notification.type == NotificationType.intake &&
                ref.read(routeSessionProvider).value?.role ==
                    FitNepRole.client),
      );
    } on NotificationNavigationException catch (error) {
      _showMessage(context, error.message, isError: true);
      return;
    }

    if (!notification.isRead) {
      unawaited(
        ref
            .read(notificationControllerProvider.notifier)
            .markAsRead(notification.id)
            .catchError((Object error) {
              if (context.mounted) {
                _showMessage(
                  context,
                  friendlyErrorMessage(
                    error,
                    action: 'mark the notification as read',
                  ),
                  isError: true,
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

  void _showMessage(
    BuildContext context,
    String message, {
    required bool isError,
    bool isSuccess = false,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : isSuccess
                    ? Icons.check_circle_outline_rounded
                    : Icons.info_outline,
                color: Theme.of(context).colorScheme.onInverseSurface,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }
}

class _MarkAllReadBar extends StatelessWidget {
  final int unreadCount;
  final bool isLoading;
  final VoidCallback onPressed;

  const _MarkAllReadBar({
    required this.unreadCount,
    required this.isLoading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      // Wraps onto two lines on narrow screens with large text instead of
      // pushing the button off the screen.
      child: LayoutBuilder(
        builder: (context, constraints) => Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              '$unreadCount unread notification${unreadCount == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 0,
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: TextButton.icon(
                onPressed: isLoading ? null : onPressed,
                icon: isLoading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.done_all_rounded, size: 18),
                label: Text(
                  isLoading ? 'Marking as read...' : 'Mark all as read',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnreadCounter extends StatelessWidget {
  final int count;

  const _UnreadCounter({required this.count});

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

class _RefreshableEmptyState extends StatelessWidget {
  final Future<void> Function() onRefresh;

  const _RefreshableEmptyState({required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => RefreshIndicator(
        color: Theme.of(context).colorScheme.primary,
        onRefresh: onRefresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 48),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const WellnessIllustration(
                    scene: WellnessScene.care,
                    size: 108,
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'No notifications yet',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Updates about diet plans, messages, tasks, and payments will appear here.',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
