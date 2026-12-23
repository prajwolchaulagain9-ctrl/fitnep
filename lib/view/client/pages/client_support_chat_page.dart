import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/queued_support_message.dart';
import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../model/support_chat/support_conversation.dart';
import '../../../model/support_chat/support_message.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../viewmodel/support_chat/support_message_queue_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';

/// The client's Staff Support chat: their one-to-one conversation with
/// FitNep support staff. Uses Cloud Firestore for real-time messaging.
///
/// Creates the conversation on the client's first support interaction,
/// or reuses the existing active conversation. Messages stream in real time
/// and read status is tracked separately for each participant.
///
/// Messages sent while offline are queued locally, shown at once with a
/// Sending indicator and retried automatically when the connection returns.
class ClientSupportChatPage extends ConsumerStatefulWidget {
  const ClientSupportChatPage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientSupportChatPage> createState() =>
      _ClientSupportChatPageState();
}

class _ClientSupportChatPageState extends ConsumerState<ClientSupportChatPage> {
  final _text = TextEditingController();

  String? _sendError;
  SupportConversation? _conversation;
  Object? _initError;
  @override
  void initState() {
    super.initState();
    _initialize();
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
      setState(() {
        _conversation = conv;
        _initError = null;
      });
      // Mark the conversation as read when the client opens it.
      unawaited(ref
          .read(supportChatControllerProvider.notifier)
          .markConversationRead(
            conversationId: conv.id,
            participantUid: widget.clientId,
          ));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _conversation = null;
        _initError = error;
      });
    }
  }

  SupportMessageQueueController get _queue =>
      ref.read(supportMessageQueueControllerProvider(widget.clientId).notifier);

  Future<void> _send() async {
    // Get conversation from local state or stream provider.
    // Use try/catch because ref.read(...).value throws if provider is in
    // loading/error state.
    SupportConversation? conv = _conversation;
    if (conv == null) {
      try {
        conv = ref.read(supportConversationProvider(widget.clientId)).value;
      } catch (_) {
        conv = null;
      }
    }
    final text = _text.text.trim();
    if (conv == null || text.isEmpty) {
      setState(() => _sendError = 'Unable to open conversation. Please try again.');
      return;
    }

    setState(() => _sendError = null);
    try {
      await _queue.queue(
        conversationId: conv.id,
        text: text,
        senderId: widget.clientId,
        senderRole: 'client',
      );
      if (!mounted) return;
      _text.clear();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sendError = friendlyErrorMessage(error, action: 'send your message');
      });
    }
  }

  /// Retries a failed queued message without creating a new one.
  Future<void> _retry(String id) async {
    try {
      await _queue.send(id);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sendError = friendlyErrorMessage(error, action: 'send your message');
      });
    }
  }

  bool get _isSending {
    final state = ref.watch(supportMessageQueueControllerProvider(widget.clientId));
    return state.value?.sending.isNotEmpty == true;
  }

  @override
  Widget build(BuildContext context) {
    // Watch the stream for real-time escalation status updates.
    final conversationAsync = ref.watch(supportConversationProvider(widget.clientId));
    return conversationAsync.when(
      loading: () {
        // While the stream is loading, show our locally stored conversation
        // if we have one (from getOrCreateConversation), otherwise show loading.
        if (_conversation != null) {
          return _buildScaffold(_conversation!);
        }
        return const Scaffold(
          body: Center(child: FitLoadingState(label: 'Opening support chat…')),
        );
      },
      error: (error, _) => Scaffold(
        body: FitErrorState(
          title: 'Could not open support chat',
          message: friendlyErrorMessage(error, action: 'open this chat'),
          onRetry: () => ref.invalidate(supportConversationProvider(widget.clientId)),
        ),
      ),
      data: (streamConversation) {
        // Use the stream conversation if available, otherwise fall back to
        // our locally stored conversation.
        final conv = streamConversation ?? _conversation;
        if (conv == null) {
          if (_initError != null) {
            return Scaffold(
              body: FitErrorState(
                title: 'Could not open support chat',
                message: friendlyErrorMessage(
                  _initError,
                  action: 'open this chat',
                ),
                onRetry: () => setState(() => _initError = null),
              ),
            );
          }
          return const Scaffold(
            body: Center(child: FitLoadingState(label: 'Opening support chat…')),
          );
        }
        return _buildScaffold(conv);
      },
    );
  }

  Widget _buildScaffold(SupportConversation conversation) {
    return Scaffold(
      appBar: const FitAppBar(title: 'Staff Support'),
      body: Column(
        children: [
          // Urgent-care notice: always visible, never scrolls away.
          const _EmergencyNotice(),
          // Escalation progress card: shown when the concern has been
          // escalated to a dietitian; hidden otherwise.
          if (conversation.status != SupportChatEscalationStatus.notEscalated)
            _EscalationProgressCard(
              conversation: conversation,
            ),
          Expanded(
            child: Consumer(
              builder: (context, ref, child) {
                final items = ref.watch(
                  supportThreadProvider(conversation.id),
                );
                if (items.isEmpty) {
                  return const FitEmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'No messages yet',
                    message:
                        'Messages with your FitNep support staff will appear here.',
                  );
                }
                // Newest first (stream returns newest first).
                final display = items.reversed.toList();
                return ListView.builder(
                  reverse: true,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  itemCount: display.length,
                  itemBuilder: (context, index) {
                    final item = display[index];
                    final isOwn =
                        item.message.senderId == widget.clientId;
                    return _MessageBubble(
                      message: item.message,
                      own: isOwn,
                      viewerId: widget.clientId,
                      deliveryState: item.deliveryState,
                      onRetry: isOwn &&
                              item.deliveryState ==
                                  SupportMessageDeliveryState.failed
                          ? () => unawaited(_retry(item.message.id))
                          : null,
                    );
                  },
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
              onSend: _send,
              sending: _isSending,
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

/// Escalation progress card shown on the client's support chat page when the
/// concern has been escalated to a dietitian.
///
/// Displays the current status, when it was escalated, the reason, and a
/// short explanation. Hidden when the conversation has not been escalated.
class _EscalationProgressCard extends StatelessWidget {
  const _EscalationProgressCard({required this.conversation});

  final SupportConversation conversation;

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  String _statusText(SupportChatEscalationStatus status) {
    switch (status) {
      case SupportChatEscalationStatus.escalated:
        return 'Your concern has been escalated to your assigned dietitian. '
            'They will review it and respond in this conversation.';
      case SupportChatEscalationStatus.inProgress:
        return 'Your dietitian is reviewing your concern and will reply in '
            'this conversation.';
      case SupportChatEscalationStatus.resolved:
        return 'Your concern has been resolved. The conversation remains open '
            'if you need further help.';
      case SupportChatEscalationStatus.notEscalated:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tone = supportChatEscalationStatusTone(conversation.status);
    final label = supportChatEscalationStatusLabel(conversation.status);
    final icon = supportChatEscalationStatusIcon(conversation.status);

    return FitCard(
      color: tone == FitTone.success
          ? colors.primaryContainer
          : tone == FitTone.warning
          ? colors.secondaryContainer
          : null,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: AppSizes.iconSmall,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dietitian Assistance',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tone == FitTone.success
                            ? Colors.green
                            : tone == FitTone.warning
                            ? Colors.orange
                            : Colors.blue,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (conversation.escalationReason != null
              && conversation.escalationReason!.isNotEmpty) ...[
            Text(
              conversation.escalationReason!,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
          ],
          if (conversation.escalatedAt != null) ...[
            Row(
              children: [
                Icon(
                  Icons.access_time_rounded,
                  size: AppSizes.iconSmall,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  'Escalated on ${_formatDate(conversation.escalatedAt!)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            _statusText(conversation.status),
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

/// One message bubble with sender name, timestamp, delivery state and retry.
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.own,
    required this.viewerId,
    this.deliveryState,
    this.onRetry,
  });

  final SupportMessage message;
  final bool own;
  final String viewerId;
  final SupportMessageDeliveryState? deliveryState;
  final VoidCallback? onRetry;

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

    // Locally queued messages show their delivery state instead of a read
    // receipt until the server confirms them.
    Widget? trailing;
    String? statusLabel;
    Color? statusColor;
    final state = deliveryState;
    if (own && state != null) {
      switch (state) {
        case SupportMessageDeliveryState.sending:
          trailing = const SizedBox.square(
            dimension: 16,
            child: FitSpinner(semanticsLabel: 'Sending message'),
          );
          statusLabel = 'Sending';
          statusColor = colors.onSurfaceVariant;
        case SupportMessageDeliveryState.sent:
          trailing = const Icon(
            Icons.done_rounded,
            size: 16,
            color: Colors.green,
          );
          statusLabel = 'Sent';
          statusColor = Colors.green;
        case SupportMessageDeliveryState.failed:
          trailing = OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.error_outline_rounded, size: 16),
            label: const Text('Retry'),
          );
          statusLabel = 'Failed';
          statusColor = colors.error;
      }
    } else if (!own) {
      final isRead = message.isReadBy(viewerId);
      trailing = Icon(
        isRead ? Icons.done_all : Icons.done,
        size: 14,
        color: colors.onSurfaceVariant,
      );
    }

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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$sender · $time',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: own
                                  ? colors.onPrimaryContainer
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                          if (statusLabel case final label?)
                            Text(
                              label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: statusColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    ?trailing,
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
    required this.onSend,
    required this.sending,
    required this.error,
    required this.textController,
  });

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
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: textController,
                  builder: (context, value, _) {
                    if (sending) {
                      return const SizedBox.square(
                        dimension: 40,
                        child: Center(child: FitSpinner()),
                      );
                    }
                    return IconButton(
                      tooltip: 'Send message',
                      onPressed: value.text.trim().isEmpty ? null : onSend,
                      icon: const Icon(Icons.send_rounded),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
