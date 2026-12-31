import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';

import '../../shared/models/assigned_client.dart';
import '../../support_chat/models/staff_chat_summary.dart';
import '../../shared/data/friendly_error.dart';
import '../../support_chat/data/support_chat_repository.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../follow_ups/add_follow_up.dart';
import '../../routes/app_routes.dart';
import '../../support_chat/widgets/support_chat_action_menu.dart';
import '../../support_chat/widgets/unread_badge.dart';

enum _ChatAction { open, archive, mute, clear, records, followUp }

class StaffChatInboxRow extends ConsumerWidget {
  const StaffChatInboxRow({
    required this.client,
    required this.summary,
    required this.onOpen,
    required this.viewerId,
    required this.onChanged,
    super.key,
  });

  final AssignedClient client;
  final StaffChatSummary? summary;
  final VoidCallback onOpen;
  final String? viewerId;
  final Future<void> Function() onChanged;

  String get _name {
    final name = client.fullName.trim();
    return name.isEmpty ? client.email : name;
  }

  Future<void> _more(BuildContext context, WidgetRef ref) async {
    final archived = summary?.archived == true;
    final muted = summary?.muted == true;
    final action = await showSupportChatActionMenu<_ChatAction>(
      context,
      label: 'Conversation actions for $_name',
      items: [
        if (summary?.latest case final preview?)
          PopupMenuItem<_ChatAction>(
            enabled: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xxs,
                children: [
                  Text(
                    'Latest from ${preview.senderRole}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  Text(
                    preview.text,
                    style: Theme.of(context).textTheme.bodyMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        supportChatAction(
          context,
          _ChatAction.open,
          'Open conversation',
          Icons.chat_bubble_outline_rounded,
        ),
        if (viewerId != null) ...[
          supportChatAction(
            context,
            _ChatAction.archive,
            archived ? 'Unarchive' : 'Archive',
            archived ? Icons.unarchive_outlined : Icons.archive_outlined,
          ),
          supportChatAction(
            context,
            _ChatAction.mute,
            muted ? 'Unmute' : 'Mute',
            muted
                ? Icons.notifications_outlined
                : Icons.notifications_off_outlined,
          ),
          supportChatAction(
            context,
            _ChatAction.clear,
            'Clear chat',
            Icons.clear_all_rounded,
            destructive: true,
          ),
        ],
        const PopupMenuDivider(),
        supportChatAction(
          context,
          _ChatAction.records,
          'Client records',
          Icons.folder_open_outlined,
        ),
        supportChatAction(
          context,
          _ChatAction.followUp,
          'Create follow-up',
          Icons.event_note_outlined,
        ),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case _ChatAction.open:
        onOpen();
      case _ChatAction.records:
        await context.pushNamed<void>(
          AppRoutes.assignedClientRecordsName,
          pathParameters: {'id': client.id},
          extra: _name,
        );
      case _ChatAction.followUp:
        await showAddFollowUp(context, ref, client.id);
      case _ChatAction.archive:
        await _change(context, ref, 'archived', !archived);
      case _ChatAction.mute:
        await _change(context, ref, 'muted', !muted);
      case _ChatAction.clear:
        final confirmed = await confirmAction(
          context,
          title: 'Clear this chat?',
          message: 'This removes earlier messages from your view. Other participants keep their history.',
          confirmLabel: 'Clear chat',
          destructive: true,
        );
        if (context.mounted && confirmed) {
          await _change(context, ref, 'clear', true);
        }
      case null:
        break;
    }
  }

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    String setting,
    bool value,
  ) async {
    final account = viewerId;
    if (account == null) return;
    try {
      await ref
          .read(supportChatRepositoryProvider)
          .changePreferences(
            client.id,
            viewerId: account,
            setting: setting,
            value: value,
          );
      if (context.mounted) await onChanged();
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'update this conversation'),
        tone: FitTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = summary?.latest;
    final unread = summary?.unreadCount;
    final hasUnread = summary != null && (unread == null || unread > 0);
    final isMuted = summary?.muted == true;
    final subtitle = preview != null
        ? switch (preview.senderRole) {
            'staff' => 'Staff: ${preview.text}',
            'dietitian' => 'Dietitian: ${preview.text}',
            _ => preview.text,
          }
        : summary != null && unread != null
        ? 'No messages yet'
        : 'Open Support Chat';
    void more() => unawaited(_more(context, ref));

    return ClipRRect(
      borderRadius: AppRadius.card,
      child: Slidable(
        groupTag: 'staff-chat-inbox',
        endActionPane: ActionPane(
          extentRatio: .58,
          motion: const DrawerMotion(),
          children: [
            SlidableAction(
              onPressed: (_) => more(),
              backgroundColor: colors.surfaceContainerHighest,
              foregroundColor: colors.onSurface,
              icon: Icons.more_horiz_rounded,
              label: 'More',
              labelStyle: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurface,
              ),
            ),
            SlidableAction(
              onPressed: (_) => showAddFollowUp(context, ref, client.id),
              backgroundColor: colors.primary,
              foregroundColor: colors.onPrimary,
              icon: Icons.event_note_outlined,
              label: 'Follow-up',
              labelStyle: theme.textTheme.labelMedium?.copyWith(
                color: colors.onPrimary,
              ),
            ),
          ],
        ),
        child: FitCard(
          padding: EdgeInsets.zero,
          child: Semantics(
            customSemanticsActions: {
              const CustomSemanticsAction(label: 'Conversation actions'): more,
            },
            child: InkWell(
              onTap: onOpen,
              onLongPress: more,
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
                              style: theme.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (isMuted)
                        Tooltip(
                          message: 'Muted conversation',
                          child: Icon(
                            Icons.notifications_off_outlined,
                            size: AppSizes.iconSmall,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      if (preview != null || hasUnread)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * .34,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            spacing: AppSpacing.xxs,
                            children: [
                              if (preview != null)
                                Text(
                                  _timestamp(context, preview.createdAt),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: hasUnread
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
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
}
