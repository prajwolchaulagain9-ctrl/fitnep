import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/queued_support_message.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../model/support_chat/support_message.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/support_chat/support_chat_firestore_repository.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../viewmodel/support_chat/support_message_queue_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// One client's Support Chat, shared by the client's own tab and the staff
/// chat: history, message box and meal photos. Both client and staff read and
/// write to the same Firestore conversation document
/// `conversations/{clientId}/messages/`, so they always see the same messages.
class SupportChatThreadView extends ConsumerStatefulWidget {
  const SupportChatThreadView({
    required this.clientId,
    required this.viewerId,
    required this.onOpenPhoto,
    this.title = 'Support Chat',
    this.onAddPhoto,
    this.onOpenPrivacy,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String title;

  /// Opens a meal photo by its record ID on the existing protected preview.
  final Future<void> Function(String recordId) onOpenPhoto;

  /// Opens the client's meals to add a photo. Client only.
  final Future<void> Function()? onAddPhoto;

  /// Opens Privacy preferences while the client's sharing is off.
  final Future<void> Function()? onOpenPrivacy;

  @override
  ConsumerState<SupportChatThreadView> createState() =>
      _SupportChatThreadViewState();
}

class _SupportChatThreadViewState extends ConsumerState<SupportChatThreadView> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _awayFromLatest = ValueNotifier(false);

  void _latest() {
    if (!mounted || !_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  late final AppLifecycleListener _lifecycle;

  /// The conversation document ID, resolved from [widget.clientId]. All
  /// participants (client and assigned staff) open the same document:
  /// `conversations/{clientId}`.
  String? _conversationId;
  bool _loadingConversation = true;
  Object? _conversationError;

  /// Whether the client has Support Chat sharing enabled. Loaded once when the
  /// conversation opens; used to show the sharing-off state instead of the
  /// message box.
  bool? _canSend;

  String? _sendError;
  bool _sending = false;
  int _refreshes = 0;

  /// The text that could not be confirmed and its request ID. Sending the
  /// same text again reuses the ID, so the server never stores it twice.
  ({String text, String requestId})? _unconfirmed;

  /// Escalation state: whether a request is in flight.
  bool _escalating = false;

  SupportChatFirestoreRepository get _repo =>
      ref.read(supportChatFirestoreRepositoryProvider);

  AuthorizationRepository get _auth =>
      ref.read(authorizationRepositoryProvider);

  bool get _ownChat => widget.clientId == widget.viewerId;

  Key _key(String name) => Key('${_ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _awayFromLatest.value = _scroll.offset > 240;
    });
    _resolveConversation();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (ModalRoute.isCurrentOf(context) ?? true) _recheck();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll.dispose();
    _awayFromLatest.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Resolves the Firestore conversation document for [widget.clientId].
  /// Creates it if it doesn't exist (client's first support interaction).
  Future<void> _resolveConversation() async {
    try {
      final conv = await _repo.getOrCreateConversation(widget.clientId);
      if (!mounted) return;
      setState(() {
        _conversationId = conv.id;
        _loadingConversation = false;
      });
      _loadCanSend();
      if (_conversationId != null) {
        unawaited(_repo.markConversationRead(
          conversationId: _conversationId!,
          participantUid: widget.viewerId,
        ));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _conversationError = error;
        _loadingConversation = false;
      });
    }
  }

  Future<void> _loadCanSend() async {
    try {
      final canSend = await _auth.canSendSupportChat(widget.clientId);
      if (mounted) setState(() => _canSend = canSend);
    } catch (_) {
      if (mounted) setState(() => _canSend = false);
    }
  }

  Future<void> _recheck() => _refresh(quiet: true, hideOnFailure: !_ownChat);

  Future<void> _openThenRecheck(Future<void> Function() open) async {
    await open();
    if (mounted) await _recheck();
  }

  Future<void> _refresh({
    bool quiet = false,
    bool hideOnFailure = false,
  }) async {
    if (_sending) return;
    setState(() => _refreshes++);
    try {
      await _resolveConversation();
      await _loadCanSend();
    } catch (error) {
      if (!mounted || quiet) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'refresh this chat'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _refreshes--);
    }
  }

  /// Queues and sends [text]. The message is saved locally before
  /// transmission, shown at once with a Sending indicator, and retried
  /// automatically on reconnection.
  Future<void> _send() async {
    final text = _text.text.trim();
    if (_sending ||
        text.isEmpty ||
        supportChatMessageLength(text) > maxSupportChatMessageLength ||
        _conversationId == null) {
      return;
    }
    final previous = _unconfirmed;
    final attempt = previous?.text == text
        ? previous!
        : (text: text, requestId: newPackageRequestId());
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final queue = ref.read(
        supportMessageQueueControllerProvider(widget.viewerId).notifier,
      );
      await queue.queue(
        conversationId: _conversationId!,
        text: text,
        senderId: widget.viewerId,
        senderRole: _ownChat ? 'client' : 'staff',
        senderName: '',
      );
      if (!mounted) return;
      _unconfirmed = null;
      _text.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => _latest());
    } on Object catch (error) {
      if (!mounted) return;
      _unconfirmed = attempt;
      final sharingOff = error is FirebaseAuthException &&
          error.code == 'sharing-required';
      _sendError = sharingOff
          ? null
          : friendlyErrorMessage(error, action: 'send your message');
      await _loadCanSend();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Retries a failed queued message without creating a new one.
  Future<void> _retry(String id) async {
    final queue = ref.read(
      supportMessageQueueControllerProvider(widget.viewerId).notifier,
    );
    await queue.send(id);
  }

  /// Opens the escalation confirmation dialog. Staff only.
  Future<void> _escalate() async {
    if (_conversationId == null) return;

    String? reason;
    String? dietitianId;

    final conversationSnapshot = await _repo.firestore
        .collection('conversations')
        .doc(_conversationId)
        .get();
    if (conversationSnapshot.exists) {
      dietitianId = conversationSnapshot.data()?['dietitian_id'] as String?;
    }

    final confirmed = await confirmAction(
      context,
      title: SupportChatScreenText.escalateTitle,
      confirmLabel: SupportChatScreenText.escalateConfirm,
      confirmKey: const Key('staff_chat_escalate_confirm'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dietitianId == null)
            Text(
              'No dietitian is assigned to this client yet. '
              'Escalation will be recorded once a dietitian is assigned.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          Text(
            SupportChatScreenText.escalateMessage(widget.title),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('staff_chat_escalation_reason'),
            decoration: InputDecoration(
              labelText: SupportChatScreenText.escalateReasonLabel,
              hintText: SupportChatScreenText.escalateReasonHint,
            ),
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (value) => reason = value.trim(),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final r = reason?.trim() ?? '';
    if (r.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showMessage(
          'Please enter a reason.',
          tone: FitTone.danger,
        );
      }
      return;
    }

    if (dietitianId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showMessage(
          'Cannot escalate: no dietitian is assigned to this client.',
          tone: FitTone.danger,
        );
      }
      return;
    }

    if (mounted) setState(() => _escalating = true);
    try {
      await _repo.escalateToDietitian(
        conversationId: _conversationId!,
        dietitianId: dietitianId,
        reason: r,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        SupportChatScreenText.escalationSuccess,
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      final message = friendlyErrorMessage(
        error,
        action: 'escalate to the dietitian',
      );
      ScaffoldMessenger.of(context).showMessage(
        message,
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _escalating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingConversation) {
      return const Scaffold(body: FitLoadingState(label: 'Opening support chat…'));
    }
    if (_conversationError != null) {
      return Scaffold(
        body: FitErrorState(
          title: 'Could not open support chat',
          message: friendlyErrorMessage(
            _conversationError,
            action: 'open this chat',
          ),
          onRetry: _resolveConversation,
        ),
      );
    }
    if (_conversationId == null) {
      return const Scaffold(
        body: FitErrorState(
          title: 'Conversation unavailable',
          message: 'Could not resolve the support conversation.',
        ),
      );
    }

    final canSend = _canSend ?? false;

    return Scaffold(
      appBar: FitAppBar(
        title: widget.title,
        subtitle: MediaQuery.textScalerOf(context).scale(16) > 20
            ? null
            : _ownChat
            ? 'Your care team'
            : 'Client conversation',
        actions: [
          if (!_ownChat)
            IconButton(
              key: const Key('staff_chat_escalate'),
              tooltip: SupportChatScreenText.escalateButton,
              onPressed: _escalating ||
                      _refreshes > 0 ||
                      _sending
                  ? null
                  : _escalate,
              icon: const Icon(LucideIcons.alertTriangle, size: 20),
            ),
          IconButton(
            tooltip: 'Refresh chat',
            onPressed: _refreshes > 0 || _sending ? null : _refresh,
            icon: const Icon(LucideIcons.refreshCw, size: 20),
          ),
        ],
      ),
      body: FitPageBody(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RefreshIndicator(
                    onRefresh: _refresh,
                    child: _Messages(
                      scroll: _scroll,
                      conversationId: _conversationId!,
                      viewerId: widget.viewerId,
                      ownChat: _ownChat,
                      emptyKey: _key('empty'),
                      onOpenPhoto: (recordId) => _openThenRecheck(
                        () => widget.onOpenPhoto(recordId),
                      ),
                      onRetry: _retry,
                    ),
                  ),
                  PositionedDirectional(
                    end: 12,
                    bottom: 10,
                    child: ValueListenableBuilder(
                      valueListenable: _awayFromLatest,
                      builder: (context, away, _) => away
                          ? FloatingActionButton.small(
                              heroTag: null,
                              tooltip: 'Jump to latest message',
                              onPressed: _latest,
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .tertiary,
                              foregroundColor: Theme.of(context)
                                  .colorScheme
                                  .onTertiary,
                              child: const Icon(LucideIcons.arrowDown),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.7,
              ),
              child: _footer(context, canSend: canSend),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, {required bool canSend}) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SingleChildScrollView(
        reverse: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_ownChat) _EmergencyNotice(key: _key('emergency')),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: canSend ? _composer(context) : _sharingOff(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sharingOff(BuildContext context) => Column(
    key: _key('sharing_off'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        SupportChatScreenText.sharingOff,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      if (widget.onOpenPrivacy case final openPrivacy?)
        TextButton(
          onPressed: () => _openThenRecheck(openPrivacy),
          child: const Text(SupportChatScreenText.openPrivacyPreferences),
        ),
    ],
  );

  Widget _composer(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sendError case final error?) ...[
          FitErrorText(error, key: _key('send_error')),
          const SizedBox(height: AppSpacing.sm),
        ],
        ValueListenableBuilder(
          valueListenable: _text,
          builder: (context, value, _) {
            final length = supportChatMessageLength(value.text);
            final tooLong = length > maxSupportChatMessageLength;
            final number = NumberFormat.decimalPattern();
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onAddPhoto case final addPhoto?)
                  IconButton(
                    key: _key('photo'),
                    tooltip: 'Add a meal photo',
                    onPressed: _sending
                        ? null
                        : () => _openThenRecheck(addPhoto),
                    color: colors.tertiary,
                    icon: const Icon(LucideIcons.camera),
                  ),
                Expanded(
                  child: TextField(
                    key: _key('input'),
                    controller: _text,
                    enabled: !_sending,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      fillColor: colors.surfaceContainerLow,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide(color: colors.outlineVariant),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide(
                          color: colors.secondary,
                          width: 2,
                        ),
                      ),
                      hintText: _ownChat ? 'Write a message' : 'Write a reply',
                      errorMaxLines: 4,
                      errorText: tooLong
                          ? 'Too long: ${number.format(length)} of '
                                '${number.format(maxSupportChatMessageLength)} '
                                'characters.'
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_sending)
                  const SizedBox.square(
                    dimension: AppSizes.tapTarget,
                    child: Center(
                      child: FitSpinner(semanticsLabel: 'Sending message'),
                    ),
                  )
                else
                  IconButton.filled(
                    key: _key('send'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      backgroundColor: colors.tertiary,
                      foregroundColor: colors.onTertiary,
                      disabledBackgroundColor: colors.surfaceContainerHighest,
                      disabledForegroundColor: colors.onSurfaceVariant,
                    ),
                    tooltip: 'Send message',
                    onPressed: length == 0 || tooLong ? null : _send,
                    icon: const Icon(LucideIcons.arrowUp, size: 24),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// The owner-approved notice above the client's message box. Tapping it shows
/// the full text; it never opens by itself.
class _EmergencyNotice extends StatelessWidget {
  const _EmergencyNotice({super.key});

  void _showDetails(BuildContext context) => unawaited(
    explainInDialog(
      context,
      title: SupportChatScreenText.emergencyTitle,
      message: SupportChatScreenText.emergencyMessage,
      buttonLabel: SupportChatScreenText.emergencyConfirm,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: Material(
        color: colors.tertiaryContainer,
        child: InkWell(
          onTap: () => _showDetails(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.tapTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: AppSizes.iconSmall,
                    color: colors.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      SupportChatScreenText.emergencyNotice,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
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
}

class _Messages extends ConsumerWidget {
  final ScrollController scroll;
  final String conversationId;
  final String viewerId;
  final bool ownChat;
  final Key emptyKey;
  final ValueChanged<String> onOpenPhoto;
  final Future<void> Function(String messageId) onRetry;

  const _Messages({
    required this.scroll,
    required this.conversationId,
    required this.viewerId,
    required this.ownChat,
    required this.emptyKey,
    required this.onOpenPhoto,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(supportThreadProvider(conversationId));
    final deliveryById = <String, SupportMessageDeliveryState?>{};
    for (final item in items) {
      deliveryById[item.message.id] = item.deliveryState;
    }
    final messages = items.map((item) => item.message).toList();
    if (messages.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: FitEmptyState(
              key: emptyKey,
              icon: Icons.chat_bubble_outline_rounded,
              title: 'No messages yet',
              message: ownChat
                  ? 'Messages with your FitNep support staff will appear here.'
                  : 'Messages with this client will appear here.',
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      reverse: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final message = messages[messages.length - 1 - index];
        final previous = index + 1 < messages.length
            ? messages[messages.length - 2 - index]
            : null;
        final day = message.createdAt.toLocal();
        final startsDay =
            previous == null ||
            !DateUtils.isSameDay(previous.createdAt.toLocal(), day);
        final grouped =
            previous != null &&
            !startsDay &&
            previous.senderId == message.senderId &&
            previous.createdAt.millisecondsSinceEpoch ~/ 60000 ==
                message.createdAt.millisecondsSinceEpoch ~/ 60000;
        final isOwn = message.senderId == viewerId;
        final deliveryState = deliveryById[message.id];
        return Column(
          key: ValueKey(message.id),
          children: [
            if (startsDay) _DayMarker(day),
            _Bubble(
              grouped: grouped,
              message: message,
              own: isOwn,
              viewerId: viewerId,
              deliveryState: deliveryState,
              onRetry: isOwn &&
                      deliveryState == SupportMessageDeliveryState.failed
                  ? () => unawaited(onRetry(message.id))
                  : null,
              onOpenPhoto: onOpenPhoto,
            ),
          ],
        );
      },
    );
  }
}

class _DayMarker extends StatelessWidget {
  const _DayMarker(this.date);
  final DateTime date;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final label = DateUtils.isSameDay(date, now)
        ? 'Today'
        : DateUtils.isSameDay(date, DateUtils.addDaysToDate(now, -1))
        ? 'Yesterday'
        : DateFormat.yMMMd().format(date);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.grouped,
    required this.message,
    required this.own,
    required this.viewerId,
    this.deliveryState,
    this.onRetry,
    required this.onOpenPhoto,
  });

  final bool grouped;
  final SupportMessage message;
  final bool own;
  final String viewerId;
  final SupportMessageDeliveryState? deliveryState;
  final VoidCallback? onRetry;
  final ValueChanged<String> onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = own ? colors.onTertiaryContainer : colors.onSurface;
    final sender = own
        ? 'You'
        : message.senderRole == 'client'
        ? message.senderName
        : '${message.senderName} · Staff';
    final time = DateFormat.jm().format(message.createdAt.toLocal());

    Widget? trailing;
    String? statusLabel;
    Color? statusColor;
    if (own && deliveryState != null) {
      switch (deliveryState!) {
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
      padding: EdgeInsets.only(top: grouped ? 3 : 12, bottom: 2),
      child: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: own
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Container(
            constraints: BoxConstraints(
              maxWidth: (constraints.maxWidth * .88).clamp(0.0, 480.0),
            ),
            decoration: BoxDecoration(
              color: own
                  ? colors.tertiaryContainer
                  : theme.cardTheme.color ?? colors.surface,
              border: own ? null : Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadiusDirectional.only(
                topStart: const Radius.circular(18),
                topEnd: const Radius.circular(18),
                bottomStart: Radius.circular(own ? 18 : 5),
                bottomEnd: Radius.circular(own ? 5 : 18),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                if (!grouped)
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$sender · $time',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: own ? colors.tertiary : colors.secondary,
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
                      if (trailing != null) trailing,
                    ],
                  ),
                if (message.text case final text?)
                  SelectableText(
                    text,
                    semanticsLabel: grouped ? '$sender · $time. $text' : null,
                    style: theme.textTheme.bodyLarge?.copyWith(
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
