import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/support_chat/support_chat_quick_reply.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_quick_replies.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class SupportChatQuickReplyChips extends ConsumerWidget {
  const SupportChatQuickReplyChips({
    required this.viewerId,
    required this.onInsert,
    required this.onBrowse,
    super.key,
  });

  final String viewerId;
  final ValueChanged<SupportChatQuickReply>? onInsert;
  final VoidCallback? onBrowse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final provider = supportChatQuickRepliesProvider(viewerId);
    return ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const Align(
            alignment: AlignmentDirectional.centerStart,
            child: FitSpinner(semanticsLabel: 'Loading quick replies'),
          ),
          error: (error, _) => FitInlineError(
            message: friendlyErrorMessage(
              error,
              action: 'load your quick replies',
            ),
            onRetry: () => ref.invalidate(provider),
          ),
          data: (replies) => Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              for (final reply in replies.take(3))
                ActionChip(
                  tooltip: 'Insert ${reply.title}',
                  label: Text(
                    reply.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: onInsert == null ? null : () => onInsert!(reply),
                ),
              if (replies.isEmpty)
                Text('No saved replies yet', style: theme.textTheme.bodySmall),
              TextButton(
                onPressed: onBrowse,
                child: Text(replies.isEmpty ? 'Manage replies' : 'Browse all'),
              ),
            ],
          ),
        );
  }
}
