import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_quick_replies.dart';
import '../../../widgets/ui/fitnep_ui.dart';

typedef _Prompt = ({String title, String text});

const _clientQuestions = <_Prompt>[
  (title: 'Swap a meal', text: 'Can I swap a meal in my plan?'),
  (title: 'Log a meal', text: 'How do I log a meal in FitNep?'),
  (title: 'Next consultation', text: 'When is my next consultation?'),
];

const _clientReplies = <_Prompt>[
  (title: 'Thanks', text: 'Thanks for the update!'),
  (title: 'Send an update', text: 'I’ll send an update soon.'),
];

const _staffStarters = <_Prompt>[
  (title: 'Ask for an update', text: 'How have things been going this week?'),
  (title: 'Acknowledge', text: 'Thanks for the update. I’ll take a look.'),
];

class SupportChatClientPrompts extends StatelessWidget {
  const SupportChatClientPrompts({required this.onInsert, super.key});

  final ValueChanged<String>? onInsert;

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(context).textTheme.labelMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xxs,
      children: [
        Text('Questions', style: label),
        _PromptChips(prompts: _clientQuestions, onInsert: onInsert),
        Text('Suggested replies', style: label),
        _PromptChips(prompts: _clientReplies, onInsert: onInsert),
      ],
    );
  }
}

class SupportChatQuickReplyChips extends ConsumerWidget {
  const SupportChatQuickReplyChips({
    required this.viewerId,
    required this.onInsert,
    required this.onBrowse,
    super.key,
  });

  final String viewerId;
  final ValueChanged<String>? onInsert;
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
          data: (replies) {
            final chips = _PromptChips(
              prompts: replies.isEmpty
                  ? _staffStarters
                  : replies
                        .take(3)
                        .map((reply) => (title: reply.title, text: reply.text)),
              onInsert: onInsert,
              trailing: TextButton(
                onPressed: onBrowse,
                child: Text(replies.isEmpty ? 'Manage replies' : 'Browse all'),
              ),
            );
            if (replies.isNotEmpty) return chips;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                Text('Starter replies', style: theme.textTheme.labelMedium),
                chips,
              ],
            );
          },
        );
  }
}

class _PromptChips extends StatelessWidget {
  const _PromptChips({
    required this.prompts,
    required this.onInsert,
    this.trailing,
  });

  final Iterable<_Prompt> prompts;
  final ValueChanged<String>? onInsert;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Dark mode: the chip theme's quieter grey is hard to read here.
    final labelStyle = theme.brightness == Brightness.dark
        ? TextStyle(color: theme.colorScheme.onSurface)
        : null;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.sm,
      children: [
        for (final prompt in prompts)
          ActionChip(
            tooltip: 'Insert ${prompt.title}',
            label: Text(
              prompt.title,
              style: labelStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: onInsert == null ? null : () => onInsert!(prompt.text),
          ),
        ?trailing,
      ],
    );
  }
}
