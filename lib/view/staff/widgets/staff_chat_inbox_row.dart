import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/support_chat/staff_chat_summary.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../follow_ups.dart';
import '../../routes/app_routes.dart';
import '../../support_chat/widgets/unread_badge.dart';

enum _ChatAction { open, records, followUp }

class StaffChatInboxRow extends ConsumerWidget {
  const StaffChatInboxRow({
    required this.client,
    required this.summary,
    required this.onOpen,
    super.key,
  });

  final AssignedClient client;
  final StaffChatSummary? summary;
  final VoidCallback onOpen;

  String get _name {
    final name = client.fullName.trim();
    return name.isEmpty ? client.email : name;
  }

  Future<void> _more(BuildContext context, WidgetRef ref) async {
    final action = await showFitSheet<_ChatAction>(
      context,
      builder: (sheetContext) => FitSheetBody(
        title: _name,
        trailing: IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.pop(sheetContext),
          icon: const Icon(Icons.close_rounded),
        ),
        children: [
          if (summary?.latest case final preview?) ...[
            FitCard(
              color: Theme.of(sheetContext).colorScheme.surfaceContainerHigh,
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xs,
                children: [
                  Text(
                    'Latest from ${preview.senderRole}',
                    style: Theme.of(sheetContext).textTheme.labelMedium,
                  ),
                  Text(
                    preview.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          FitCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                FitSettingsTile(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'Open conversation',
                  onTap: () => Navigator.pop(sheetContext, _ChatAction.open),
                ),
                const Divider(),
                FitSettingsTile(
                  icon: Icons.folder_open_rounded,
                  title: 'Client records',
                  onTap: () => Navigator.pop(sheetContext, _ChatAction.records),
                ),
                const Divider(),
                FitSettingsTile(
                  icon: Icons.event_note_outlined,
                  title: 'Create follow-up',
                  tone: FitTone.review,
                  onTap: () =>
                      Navigator.pop(sheetContext, _ChatAction.followUp),
                ),
              ],
            ),
          ),
        ],
      ),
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
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = summary?.latest;
    final unread = summary?.unreadCount;
    final hasUnread = summary != null && (unread == null || unread > 0);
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
