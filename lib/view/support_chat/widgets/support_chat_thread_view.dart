import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../follow_ups.dart';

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

  /// The text that could not be confirmed and its request ID. Sending the
  /// same text again reuses the ID, so the server never stores it twice.
  ({String text, String requestId})? _unconfirmed;
  String? _sendError;
  bool _sending = false;
  int _refreshes = 0;

  /// Escalation state: whether a request is in flight. Used to disable the
  /// escalate button while a request is being processed.
  bool _escalating = false;

  SupportChatTarget get _target =>
      (clientId: widget.clientId, viewerId: widget.viewerId);

  SupportChatController get _controller =>
      ref.read(supportChatControllerProvider(_target).notifier);

  bool get _ownChat => widget.clientId == widget.viewerId;

  Key _key(String name) => Key('${_ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _awayFromLatest.value = _scroll.offset > 240;
    });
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
    _scroll.dispose();
    _awayFromLatest.dispose();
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
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'refresh this chat'),
        tone: FitTone.danger,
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
      WidgetsBinding.instance.addPostFrameCallback((_) => _latest());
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

  /// Opens the escalation confirmation dialog. Staff only.
  ///
  /// The server determines the assigned dietitian — the Flutter app never
  /// sends a dietitian ID. Uses [confirmAction] for a simple, reliable dialog
  /// lifecycle.
  Future<void> _escalate() async {
    String? reason;

    final confirmed = await confirmAction(
      context,
      title: SupportChatScreenText.escalateTitle,
      confirmLabel: SupportChatScreenText.escalateConfirm,
      confirmKey: const Key('staff_chat_escalate_confirm'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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

    if (mounted) setState(() => _escalating = true);
    try {
      await _controller.escalate(r);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        SupportChatScreenText.escalationSuccess,
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is SupportChatFailure
          ? error.message
          : friendlyErrorMessage(error, action: 'escalate to the dietitian');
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
    final thread = ref.watch(supportChatControllerProvider(_target));
    return Scaffold(
      appBar: FitAppBar(
        title: widget.title,
        subtitle: MediaQuery.textScalerOf(context).scale(16) > 20
            ? null
            : _ownChat
            ? 'Your care team'
            : 'Client conversation',
        actions: [
          if (!_ownChat && thread.hasValue && !thread.hasError)
            AddFollowUp(widget.clientId, chat: true, compact: true),
          if (!_ownChat && thread.hasValue && !thread.hasError)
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
        child: thread.when(
          skipLoadingOnRefresh: false,
          loading: () => const FitLoadingState(label: 'Loading messages'),
          error: (error, _) => _unavailable(error),
          data: (data) => LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RefreshIndicator(
                        onRefresh: _refresh,
                        child: _Messages(
                          scroll: _scroll,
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
                      if (data.messages.isNotEmpty)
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

class _Messages extends StatelessWidget {
  final ScrollController scroll;
  const _Messages({
    required this.scroll,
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
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      reverse: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      itemCount: messages.length + (hasOlder ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == messages.length) return _older();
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
        return Column(
          key: ValueKey(message.id),
          children: [
            if (startsDay) _DayMarker(day),
            _Bubble(
              grouped: grouped,
              message: message,
              own: message.senderId == viewerId,
              onOpenPhoto: onOpenPhoto,
            ),
          ],
        );
      },
    );
  }

  Widget _older() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FitLoadMore(
      label: 'Load older messages',
      loading: thread.loadingOlder,
      loadingLabel: 'Loading older messages',
      error: switch (thread.olderError) {
        null => null,
        final error => friendlyErrorMessage(
          error,
          action: 'load older messages',
        ),
      },
      onPressed: onLoadOlder,
    ),
  );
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
    required this.onOpenPhoto,
  });

  final bool grouped;
  final SupportChatMessage message;
  final bool own;
  final ValueChanged<String> onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = own ? colors.onTertiaryContainer : colors.onSurface;
    final sender = own
        ? 'You'
        : message.fromClient
        ? message.senderName
        : '${message.senderName} · Staff';
    final time = DateFormat.jm().format(message.createdAt.toLocal());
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
                  Text(
                    '$sender · $time',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: own ? colors.tertiary : colors.secondary,
                    ),
                  ),
                if (message.text case final text?)
                  SelectableText(
                    text,
                    semanticsLabel: grouped ? '$sender · $time. $text' : null,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                if (message.photoRecordId case final recordId?)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: own
                          ? colors.surface
                          : colors.tertiaryContainer,
                      foregroundColor: colors.onTertiaryContainer,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () => onOpenPhoto(recordId),
                    icon: const Icon(LucideIcons.image),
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
