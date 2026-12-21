import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_conversation.dart';
import '../../../model/support_chat/support_message.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The client's Staff Support chat: their one-to-one conversation with
/// FitNep support staff. Uses Cloud Firestore for real-time messaging.
///
/// Creates the conversation on the client's first support interaction,
/// or reuses the existing active conversation. Messages stream in real time
/// and read status is tracked separately for each participant.
class ClientSupportChatPage extends ConsumerStatefulWidget {
  const ClientSupportChatPage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientSupportChatPage> createState() =>
      _ClientSupportChatPageState();
}

class _ClientSupportChatPageState extends ConsumerState<ClientSupportChatPage> {
  final _text = TextEditingController();

  SupportConversation? _conversation;
  bool _sending = false;
  String? _sendError;

  @override
  void initState() {
    super.initState();
    _initialize();
    // Mark the conversation as read when the client opens it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _conversation != null) {
        ref.read(supportChatControllerProvider.notifier).markConversationRead(
              conversationId: _conversation!.id,
              participantUid: widget.clientId,
            );
      }
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      final conv = await ref
          .read(supportChatControllerProvider.notifier)
          .getOrCreateConversation(widget.clientId);
      if (!mounted) return;
      setState(() => _conversation = conv);
    } catch (error) {
      if (!mounted) return;
      setState(() => _conversation = null);
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (_conversation == null || _sending || text.isEmpty) return;

    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      await ref
          .read(supportChatControllerProvider.notifier)
          .sendMessage(conversationId: _conversation!.id, text: text);
      if (!mounted) return;
      _text.clear();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sendError = 'FitNep could not send your message. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const FitAppBar(title: 'Staff Support'),
      body: _conversation == null
          ? const Center(child: FitLoadingState(label: 'Opening support chat…'))
          : Column(
              children: [
                // Urgent-care notice: always visible, never scrolls away.
                const _EmergencyNotice(),
                Expanded(
                  child: Consumer(
                    builder: (context, ref, child) {
                      final messagesAsync = ref.watch(
                        supportMessagesProvider(_conversation!.id),
                      );
                      return messagesAsync.when(
                        data: (messages) {
                          if (messages.isEmpty) {
                            return const FitEmptyState(
                              icon: Icons.chat_bubble_outline_rounded,
                              title: 'No messages yet',
                              message:
                                  'Messages with your FitNep support staff will appear here.',
                            );
                          }
                          // Newest first (stream returns newest first).
                          final display = messages.reversed.toList();
                          return ListView.builder(
                            reverse: true,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                            itemCount: display.length,
                            itemBuilder: (context, index) {
                              final message = display[index];
                              final isOwn =
                                  message.senderId == widget.clientId;
                              return _MessageBubble(
                                message: message,
                                own: isOwn,
                              );
                            },
                          );
                        },
                        loading: () => const Center(
                          child: FitLoadingState(label: 'Loading messages'),
                        ),
                        error: (error, _) => Center(
                          child: FitErrorState(
                            title: 'This chat is not available',
                            message: friendlyErrorMessage(
                              error,
                              action: 'load this chat',
                            ),
                            onRetry: () => ref
                                .refresh(supportMessagesProvider(
                                    _conversation!.id)),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                // Message composer: scrolls with keyboard, never takes all room.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.35,
                  ),
                  child: _Composer(
                    conversationId: _conversation!.id,
                    onSend: _send,
                    sending: _sending,
                    error: _sendError,
                    textController: _text,
                  ),
                ),
              ],
            ),
    );
  }
}

/// The always-visible urgent-care notice above the message box.
class _EmergencyNotice extends StatelessWidget {
  const _EmergencyNotice();

  void _showDetails(BuildContext context) => unawaited(
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Support Chat is not an emergency service'),
            content: const Text(
              'Messages are not monitored around the clock and may not be '
              'answered right away. Support Chat is not a substitute for '
              'medical care. If you have chest pain, difficulty breathing, '
              'severe bleeding, fainting, a severe allergic reaction or any '
              'other urgent symptoms, call your local emergency number or '
              'go to the nearest hospital immediately.',
            ),
            actions: [
              TextButton(
                onPressed: () => context.pop(),
                child: const Text('I understand'),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      child: Material(
        color: colors.surfaceContainerHighest,
        child: InkWell(
          onTap: () => _showDetails(context),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 8,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                ),
                Expanded(
                  child: Text(
                    'Not for emergencies. If you need urgent medical help, '
                    'call your local emergency number or go to the nearest '
                    'hospital.',
                    style: TextStyle(fontSize: 12),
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

/// One message bubble with sender name, timestamp, and read indicator.
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.own,
  });

  final SupportMessage message;
  final bool own;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = own ? colors.onPrimaryContainer : colors.onSurface;
    final sender = own
        ? 'You'
        : message.senderRole == 'client'
        ? message.senderName
        : '${message.senderName} · Staff';
    final time = '${message.createdAt.hour}:${message.createdAt.minute.toString().padLeft(2, '0')}';
    final isRead = own || message.isReadBy('staff');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: own
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: 0.88,
          alignment: own
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: FitCard(
            color: own ? colors.primaryContainer : null,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$sender · $time',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: own
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (!own)
                      Icon(
                        isRead ? Icons.done_all : Icons.done,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                  ],
                ),
                SelectableText(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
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

/// The message composer: input field + send button.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.conversationId,
    required this.onSend,
    required this.sending,
    required this.error,
    required this.textController,
  });

  final String conversationId;
  final VoidCallback onSend;
  final bool sending;
  final String? error;
  final TextEditingController textController;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[
              FitErrorText(error!),
              const SizedBox(height: AppSpacing.sm),
            ],
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: textController,
                    enabled: !sending,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: 'Write a message',
                      errorMaxLines: 4,
                    ),
                    onSubmitted: sending ? null : (_) => onSend(),
                  ),
                ),
                const SizedBox(width: 8),
                if (sending)
                  const SizedBox.square(
                    dimension: 40,
                    child: Center(child: FitSpinner()),
                  )
                else
                  IconButton(
                    tooltip: 'Send message',
                    onPressed:
                        textController.text.trim().isEmpty || sending
                            ? null
                            : onSend,
                    icon: const Icon(Icons.send_rounded),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
