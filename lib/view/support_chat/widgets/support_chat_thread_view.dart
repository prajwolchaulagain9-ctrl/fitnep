import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// One client's Support Chat, shared by the client's own tab and the staff
/// chat: history, message box and meal photos. The server decides access,
/// order and visibility; nothing is polled.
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
  late final AppLifecycleListener _lifecycle;

  /// The text that could not be confirmed and its request ID. Sending the
  /// same text again reuses the ID, so the server never stores it twice.
  ({String text, String requestId})? _unconfirmed;
  String? _sendError;
  bool _sending = false;
  int _refreshes = 0;

  SupportChatTarget get _target =>
      (clientId: widget.clientId, viewerId: widget.viewerId);

  SupportChatController get _controller =>
      ref.read(supportChatControllerProvider(_target).notifier);

  bool get _ownChat => widget.clientId == widget.viewerId;

  Key _key(String name) => Key('${_ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        // A page opened from here checks its own access; this one is checked
        // again when the reader returns to it.
        if (ModalRoute.isCurrentOf(context) ?? true) _recheck();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _text.dispose();
    super.dispose();
  }

  /// After being away, staff keep the messages only if the server confirms
  /// they still may read them. A client keeps their own chat on screen.
  Future<void> _recheck() => _refresh(quiet: true, hideOnFailure: !_ownChat);

  Future<void> _openThenRecheck(Future<void> Function() open) async {
    await open();
    if (mounted) await _recheck();
  }

  Future<void> _refresh({
    bool quiet = false,
    bool hideOnFailure = false,
  }) async {
    // Sending checks access and refreshes by itself.
    if (_sending) return;
    setState(() => _refreshes++);
    try {
      await _controller.refresh(hideOnFailure: hideOnFailure);
    } catch (error) {
      if (!mounted || quiet) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            friendlyErrorMessage(error, action: 'refresh this chat'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _refreshes--);
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (_sending ||
        text.isEmpty ||
        supportChatMessageLength(text) > maxSupportChatMessageLength) {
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
      await _controller.send(text, requestId: attempt.requestId);
      if (!mounted) return;
      _unconfirmed = null;
      _text.clear();
    } catch (error) {
      if (!mounted) return;
      _unconfirmed = attempt;
      // With sharing off, the notice that replaces the message box says so.
      final sharingOff =
          error is SupportChatFailure &&
          error.kind == SupportChatFailureKind.sharingOff;
      _sendError = sharingOff
          ? null
          : friendlyErrorMessage(error, action: 'send your message');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final thread = ref.watch(supportChatControllerProvider(_target));
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Refresh chat',
            onPressed: _refreshes > 0 || _sending ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: thread.when(
              skipLoadingOnRefresh: false,
              loading: () => const FitLoadingState(label: 'Loading messages'),
              error: (error, _) => _unavailable(error),
              data: (data) => LayoutBuilder(
                builder: (context, constraints) => Column(
                  children: [
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _refresh,
                        child: _Messages(
                          thread: data,
                          viewerId: widget.viewerId,
                          ownChat: _ownChat,
                          emptyKey: _key('empty'),
                          onLoadOlder: _controller.loadOlder,
                          onOpenPhoto: (recordId) => _openThenRecheck(
                            () => widget.onOpenPhoto(recordId),
                          ),
                        ),
                      ),
                    ),
                    // Scrolls when large text and the keyboard leave little
                    // room, and never takes all of it from the messages.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight * 0.7,
                      ),
                      child: _footer(context, canSend: data.canSend),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _unavailable(Object error) {
    final kind = error is SupportChatFailure ? error.kind : null;
    if (kind == SupportChatFailureKind.locked) {
      return FitEmptyState(
        key: _key('locked'),
        icon: Icons.lock_outline_rounded,
        title: _ownChat
            ? SupportChatScreenText.lockedTitle
            : 'This chat is not open yet',
        message: '$error',
      );
    }
    return FitErrorState(
      title: kind == SupportChatFailureKind.accessDenied && !_ownChat
          ? SupportChatScreenText.staffUnavailableTitle
          : 'This chat is not available',
      message: friendlyErrorMessage(error, action: 'load this chat'),
      onRetry: () => ref.invalidate(supportChatControllerProvider(_target)),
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
        // Keeps the message box in view when the notice above it is tall.
        reverse: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_ownChat) _EmergencyNotice(key: _key('emergency')),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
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
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sendError case final error?) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              key: _key('send_error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
          const SizedBox(height: 8),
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
                    icon: const Icon(Icons.add_a_photo_outlined),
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
                const SizedBox(width: 4),
                if (_sending)
                  const SizedBox.square(
                    dimension: 48,
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        semanticsLabel: 'Sending message',
                      ),
                    ),
                  )
                else
                  IconButton(
                    key: _key('send'),
                    tooltip: 'Send message',
                    onPressed: length == 0 || tooLong ? null : _send,
                    icon: const Icon(Icons.send_rounded),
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
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text(SupportChatScreenText.emergencyTitle),
        content: const Text(SupportChatScreenText.emergencyMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(SupportChatScreenText.emergencyConfirm),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: Material(
        color: colors.surfaceContainerHighest,
        child: InkWell(
          onTap: () => _showDetails(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 20,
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

class _Messages extends StatelessWidget {
  const _Messages({
    required this.thread,
    required this.viewerId,
    required this.ownChat,
    required this.emptyKey,
    required this.onLoadOlder,
    required this.onOpenPhoto,
  });

  final SupportChatThread thread;
  final String viewerId;
  final bool ownChat;
  final Key emptyKey;
  final VoidCallback onLoadOlder;
  final ValueChanged<String> onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final messages = thread.messages;
    final hasOlder = thread.nextBefore != null;
    if (messages.isEmpty && !hasOlder) {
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
    // Reversed, so the list opens at the newest message, at the bottom, and
    // "Load older messages" sits above the oldest one. The order itself is
    // the server's.
    return ListView.builder(
      reverse: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      itemCount: messages.length + (hasOlder ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == messages.length) return _older(context);
        final message = messages[messages.length - 1 - index];
        return _Bubble(
          key: ValueKey(message.id),
          message: message,
          own: message.senderId == viewerId,
          onOpenPhoto: onOpenPhoto,
        );
      },
    );
  }

  Widget _older(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: thread.loadingOlder
        ? const FitLoadingState(label: 'Loading older messages')
        : Column(
            children: [
              if (thread.olderError case final error?)
                Text(
                  friendlyErrorMessage(error, action: 'load older messages'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              TextButton(
                onPressed: onLoadOlder,
                child: const Text('Load older messages'),
              ),
            ],
          ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.own,
    required this.onOpenPhoto,
    super.key,
  });

  final SupportChatMessage message;
  final bool own;
  final ValueChanged<String> onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = own ? colors.onPrimaryContainer : colors.onSurface;
    final sender = own
        ? 'You'
        : message.fromClient
        ? message.senderName
        : '${message.senderName} · Staff';
    final time = DateFormat.MMMd().add_jm().format(message.createdAt.toLocal());
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: own
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: 0.86,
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
                Text(
                  '$sender · $time',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: own
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                  ),
                ),
                if (message.text case final text?)
                  SelectableText(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                    ),
                  ),
                if (message.photoRecordId case final recordId?)
                  TextButton.icon(
                    onPressed: () => onOpenPhoto(recordId),
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('View meal photo'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
