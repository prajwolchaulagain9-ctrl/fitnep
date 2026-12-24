import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../viewmodel/staff/staff_client_directory_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/status_badges.dart';
import '../../support_chat/widgets/support_chat_escalation_actions.dart';
import '../../support_chat/widgets/unread_badge.dart';

/// The dietitian's Staff Support conversation history.
///
/// Lists the dietitian's assigned clients whose Support Chat conversations
/// the dietitian is authorised to access. Each row shows the client name,
/// the latest message preview and time, and the escalation status where
/// applicable. Tapping a row opens the read-only conversation history.
class DietitianStaffSupportHistoryPage extends ConsumerWidget {
  const DietitianStaffSupportHistoryPage({super.key});

  static const keyPrefix = 'dietitian_staff_support_history';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final directory = ref.watch(staffClientDirectoryProvider);
    final session = ref.watch(routeSessionProvider).asData?.value;
    final viewerId = session?.uid;

    return Scaffold(
      appBar: const FitAppBar(title: 'Staff Support History'),
      body: directory.when(
        skipLoadingOnRefresh: false,
        loading: () =>
            const FitLoadingState(label: 'Loading your clients'),
        error: (error, _) => FitErrorState(
          key: const Key('${keyPrefix}_error'),
          title: 'Could not load your clients',
          message: friendlyErrorMessage(
            error,
            action: 'load your clients',
          ),
          onRetry: () async => ref.invalidate(staffClientDirectoryProvider),
        ),
        data: (data) {
          if (data.clients.isEmpty) {
            return FitPageList(
              onRefresh: () async =>
                  ref.invalidate(staffClientDirectoryProvider),
              children: const [
                FitEmptyState(
                  key: Key('${keyPrefix}_empty'),
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'No assigned clients',
                  message:
                      'Clients assigned to you will appear here. Open a client to view their Support Chat history.',
                ),
              ],
            );
          }

          return _ClientList(
            key: Key(keyPrefix),
            clients: data.clients,
            viewerId: viewerId ?? '',
            onOpenClient: (clientId) =>
                context.push(AppRoutes.dietitianClientSupportPath(clientId)),
          );
        },
      ),
    );
  }
}

/// One client row in the dietitian's Staff Support history list.
class _ClientList extends ConsumerWidget {
  const _ClientList({
    super.key,
    required this.clients,
    required this.viewerId,
    required this.onOpenClient,
  });

  final List<AssignedClient> clients;
  final String viewerId;
  final ValueChanged<String> onOpenClient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FitPageList(
      onRefresh: () async => ref.invalidate(staffClientDirectoryProvider),
      children: [
        for (final client in clients)
          _SupportHistoryRow(
            key: ValueKey(client.id),
            client: client,
            viewerId: viewerId,
            onOpen: () => onOpenClient(client.id),
          ),
      ],
    );
  }
}

/// One client entry: name, latest message preview and time, escalation status.
class _SupportHistoryRow extends ConsumerWidget {
  const _SupportHistoryRow({
    super.key,
    required this.client,
    required this.viewerId,
    required this.onOpen,
  });

  final AssignedClient client;
  final String viewerId;
  final VoidCallback onOpen;

  String get _name {
    final name = client.fullName.trim();
    return name.isEmpty ? client.email : name;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryTarget = (viewerId: viewerId, clientIds: client.id);
    final escalationTarget = (clientId: client.id, viewerId: viewerId);
    final summary = ref.watch(staffChatInboxProvider(summaryTarget));
    final escalation = ref.watch(supportChatEscalationProvider(escalationTarget));

    final preview = summary.value?[client.id]?.latest;
    final unread = summary.value?[client.id]?.unreadCount;
    final hasUnread = summary.value?[client.id] != null &&
        (unread == null || unread > 0);
    final escalationStatus = escalation.value?.status;
    final hasEscalation = escalationStatus != null &&
        escalationStatus != SupportChatEscalationStatus.notEscalated;

    final subtitle = preview != null
        ? switch (preview.senderRole) {
            'client' => 'Client: ${preview.text}',
            'staff' => 'Staff: ${preview.text}',
            'dietitian' => 'Dietitian: ${preview.text}',
            _ => preview.text,
          }
        : summary.hasError
        ? 'Conversation unavailable'
        : 'No messages yet';

    return ClipRRect(
      borderRadius: AppRadius.card,
      child: FitCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                spacing: AppSpacing.md,
                children: [
                  FitAvatar(name: _name),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpacing.hairline,
                      children: [
                        Text(
                          _name,
                          style: themeText(context).titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          subtitle,
                          style: themeText(context).bodyMedium?.copyWith(
                            color: themeColor(context).onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (hasEscalation)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: StatusChip(
                              label: supportChatEscalationStatusLabel(
                                escalationStatus,
                              ),
                              tone: supportChatEscalationStatusTone(
                                escalationStatus,
                              ),
                              icon: supportChatEscalationStatusIcon(
                                escalationStatus,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.34,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: AppSpacing.xxs,
                      children: [
                        if (preview != null)
                          Text(
                            _timestamp(context, preview.createdAt),
                            style: themeText(context).bodySmall?.copyWith(
                              color: hasUnread
                                  ? themeColor(context).primary
                                  : themeColor(context).onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (hasUnread)
                          if (unread == null)
                            const UnreadBadge()
                          else
                            Semantics(
                              label: unread == 1
                                  ? '1 unread message'
                                  : '$unread unread messages',
                              excludeSemantics: true,
                              child: Badge.count(
                                count: unread,
                                maxCount: 99,
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _timestamp(BuildContext context, DateTime createdAt) {
    final local = createdAt.toLocal();
    final today = DateTime.now();
    final format = MaterialLocalizations.of(context);
    if (DateUtils.isSameDay(local, today)) {
      return format.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
    }
    if (DateUtils.isSameDay(
      local,
      DateTime(today.year, today.month, today.day - 1),
    )) {
      return 'Yesterday';
    }
    return local.year == today.year
        ? format.formatShortMonthDay(local)
        : format.formatCompactDate(local);
  }

  TextTheme themeText(BuildContext context) => Theme.of(context).textTheme;
  ColorScheme themeColor(BuildContext context) => Theme.of(context).colorScheme;
}
