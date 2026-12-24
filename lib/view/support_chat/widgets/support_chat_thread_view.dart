import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/queued_support_message.dart';
import '../../../model/support_chat/support_chat_attachment_draft.dart';
import '../../../model/support_chat/support_chat_escalation_audit.dart';
import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../repo/support_chat/support_chat_repository.dart';
import '../../../viewmodel/shared/connection_status.dart';
import '../../../viewmodel/support_chat/support_message_queue_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../../follow_ups.dart';
import '../pages/support_chat_attachment_page.dart';
import 'support_chat_composer.dart';
import 'support_chat_file_card.dart';
import 'support_chat_escalation_actions.dart';
import 'support_chat_reply.dart';

/// One client's Support Chat, shared by the client's own tab and the staff
/// chat: history, message box and meal photos. The server decides access,
/// order and visibility. Only visible messages are checked for receipts.
class SupportChatThreadView extends ConsumerStatefulWidget {
  const SupportChatThreadView({
    required this.clientId,
    required this.viewerId,
    this.onOpenPhoto,
    this.showEscalation = false,
    this.escalationOnly = false,
    this.readOnly = false,
    this.searchEnabled = false,
    this.title = 'Support Chat',
    this.onAddPhoto,
    this.onOpenPrivacy,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String title;
  final bool showEscalation;
  final bool escalationOnly;

  /// When true, the conversation is shown read-only: no message composer,
  /// no reply or delete actions are available. Existing client and staff
  /// chat behaviour is unchanged (defaults to false).
  final bool readOnly;

  /// When true, enables keyword and date-range search over the full
  /// conversation history. Existing client and staff chat behaviour is
  /// unchanged (defaults to false).
  final bool searchEnabled;

  /// Opens a meal photo by its record ID on the existing protected preview.
  final Future<void> Function(String recordId)? onOpenPhoto;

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
  final _messagesViewport = GlobalKey();
  final _messageKeys = <String, GlobalKey>{};
  final _read = <String>{};
  final _seen = <String>{};
  final _checked = <String>{};
  late final Timer _receiptsTimer;
  bool _receiptsScheduled = false;
  bool _updatingReceipts = false;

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
  ({String text, String requestId, String? replyToMessageId})? _unconfirmed;
  // Staff and dietitian sends stay in this thread while awaiting confirmation.
  ({String text, SupportChatReplyQuote? replyTo})? _sendingText;
  SupportChatReplyQuote? _replyTo;
  String? _sendError;
  bool _sending = false;
  int _refreshes = 0;
  bool _refreshFromToolbar = false;

  // Search state (only used when widget.searchEnabled is true).
  final TextEditingController _searchKeywordController = TextEditingController();
  DateTime? _searchStartDate;
  DateTime? _searchEndDate;
  bool _searchActive = false;
  List<SupportChatMessage> _allMessages = const <SupportChatMessage>[];
  List<SupportChatMessage> _searchResults = const <SupportChatMessage>[];
  bool _isLoadingAllMessages = false;

  SupportChatTarget get _target =>
      (clientId: widget.clientId, viewerId: widget.viewerId);

  SupportChatController get _controller =>
      ref.read(supportChatControllerProvider(_target).notifier);

  bool get _ownChat => widget.clientId == widget.viewerId;

  SupportMessageQueueController get _outbox =>
      ref.read(supportMessageQueueControllerProvider(widget.viewerId).notifier);

  Key _key(String name) => Key('${_ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _awayFromLatest.value = _scroll.offset > 240;
      _scheduleReceipts();
    });
    _receiptsTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_syncReceipts(checkAgain: true)),
    );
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
    _receiptsTimer.cancel();
    _lifecycle.dispose();
    _scroll.dispose();
    _awayFromLatest.dispose();
    _text.dispose();
    super.dispose();
  }

  void _scheduleReceipts() {
    if (_receiptsScheduled) return;
    _receiptsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _receiptsScheduled = false;
      unawaited(_syncReceipts());
    });
  }

  Future<void> _syncReceipts({bool checkAgain = false}) async {
    if (!mounted ||
        _updatingReceipts ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final thread = ref
        .read(supportChatControllerProvider(_target))
        .asData
        ?.value;
    if (thread == null || (!thread.canSend && !checkAgain)) return;

    final viewport = _messageBounds(_messagesViewport);
    if (viewport == null) return;
    if (checkAgain && widget.showEscalation) {
      ref.invalidate(supportChatEscalationProvider(_target));
    }
    final checkForNewMessages =
        thread.canSend && checkAgain && !_awayFromLatest.value && !_sending;
    final read = <String>[];
    final outgoing = <String>[];
    for (final message
        in thread.canSend
            ? thread.messages.reversed
            : const <SupportChatMessage>[]) {
      final bounds = _messageBounds(_messageKeys[message.id]);
      if (bounds == null || !bounds.overlaps(viewport)) continue;
      final height = bounds.intersect(viewport).height;
      if (height < (bounds.height < 24 ? bounds.height : 24)) continue;
      if (message.senderId == widget.viewerId) {
        if (outgoing.length < 30 &&
            !message.seenByRecipient &&
            !_seen.contains(message.id) &&
            (checkAgain || !_checked.contains(message.id))) {
          outgoing.add(message.id);
        }
      } else if (message.fromClient != _ownChat &&
          read.length < 30 &&
          !_read.contains(message.id)) {
        read.add(message.id);
      }
    }
    if (read.isEmpty && outgoing.isEmpty && !checkAgain) return;

    final target = _target;
    _updatingReceipts = true;
    try {
      final receipts = await _controller.syncReceipts(
        read: read,
        outgoing: outgoing,
        checkForNewMessages: checkForNewMessages,
        latestMessageId: thread.messages.lastOrNull?.id,
        visibilityRevision: checkAgain ? thread.visibilityRevision : null,
      );
      if (!mounted || target != _target) return;
      _read.addAll(receipts.read);
      _checked.addAll(outgoing);
      if (receipts.seen.any((id) => !_seen.contains(id))) {
        setState(() => _seen.addAll(receipts.seen));
      }
      if (receipts.historyChanged && _refreshes == 0) {
        await _refresh(quiet: true, hideOnFailure: true);
      } else if (receipts.hasNewMessages &&
          !_awayFromLatest.value &&
          _refreshes == 0) {
        await _refresh(quiet: true);
      }
    } catch (error, stack) {
      // An unavailable receipt can wait. A definitive access denial clears the view.
      if (mounted &&
          target == _target &&
          error is SupportChatFailure &&
          (error.kind == SupportChatFailureKind.accessDenied ||
              error.kind == SupportChatFailureKind.sessionExpired)) {
        _controller.reportSendFailure(error, stack);
      }
    } finally {
      _updatingReceipts = false;
    }
  }

  Rect? _messageBounds(GlobalKey? key) {
    final render = key?.currentContext?.findRenderObject();
    return render is RenderBox && render.attached && render.hasSize
        ? render.localToGlobal(Offset.zero) & render.size
        : null;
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
    bool fromToolbar = false,
  }) async {
    // Sending checks access and refreshes by itself. A staff access recheck
    // can supersede a foreground refresh when the app resumes.
    if (_sending || (_refreshes > 0 && !hideOnFailure)) return;
    setState(() {
      _refreshes++;
      if (fromToolbar) _refreshFromToolbar = true;
    });
    try {
      await _controller.refresh(hideOnFailure: hideOnFailure);
      if (mounted && widget.showEscalation) {
        ref.invalidate(supportChatEscalationProvider(_target));
      }
    } catch (error) {
      if (!mounted || quiet) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'refresh this chat'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) {
        setState(() {
          _refreshes--;
          if (_refreshes == 0) _refreshFromToolbar = false;
        });
      }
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
    final replyTo = _replyTo;
    final attempt =
        previous?.text == text &&
            previous?.replyToMessageId == replyTo?.messageId
        ? previous!
        : (
            text: text,
            requestId: newPackageRequestId(),
            replyToMessageId: replyTo?.messageId,
          );
    setState(() {
      _sending = true;
      _sendError = null;
      if (!_ownChat) _sendingText = (text: text, replyTo: replyTo);
    });
    if (!_ownChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _latest());
    }
    try {
      if (_ownChat) {
        final outbox = _outbox;
        await outbox.queue(
          requestId: attempt.requestId,
          text: attempt.text,
          replyToMessageId: attempt.replyToMessageId,
        );
        if (mounted &&
            ref.read(connectionStatusProvider) !=
                ConnectionStatus.unreachable) {
          await _sendQueued(attempt.requestId);
        }
      } else {
        await _controller.send(
          text,
          requestId: attempt.requestId,
          replyToMessageId: attempt.replyToMessageId,
          onConfirmed: () {
            if (mounted) setState(() => _sendingText = null);
          },
        );
      }
      if (!mounted) return;
      _unconfirmed = null;
      _replyTo = null;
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
      if (mounted) {
        setState(() {
          _sending = false;
          _sendingText = null;
        });
      }
    }
  }

  Future<void> _sendQueued(String requestId) async {
    final failure = await _outbox.send(requestId);
    if (mounted && failure != null) _controller.reportSendFailure(failure);
  }

  Future<void> _outboxAction(
    Future<void> Function() action,
    String label,
  ) async {
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showMessage(
          friendlyErrorMessage(error, action: label),
          tone: FitTone.danger,
        );
      }
    }
  }

  /// Loads every message page for the current conversation so that client-side
  /// search can filter over the complete history. Existing pagination is
  /// unchanged when search is disabled.
  Future<void> _loadAllMessages() async {
    if (!widget.searchEnabled || _isLoadingAllMessages) return;
    setState(() => _isLoadingAllMessages = true);
    try {
      final repository = ref.read(supportChatRepositoryProvider);
      final collected = <SupportChatMessage>[];
      String? before;
      do {
        final page = await repository.history(
          widget.clientId,
          viewerId: widget.viewerId,
          before: before,
        );
        collected.addAll(page.messages);
        before = page.nextBefore;
        if (!mounted) return;
      } while (before != null);
      if (!mounted) return;
      setState(() {
        _allMessages = List<SupportChatMessage>.unmodifiable(collected);
        _applyFilters();
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'load conversation history'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _isLoadingAllMessages = false);
    }
  }

  /// Filters [_allMessages] by the current keyword and date-range selections.
  void _applyFilters() {
    final keyword = _searchKeywordController.text.trim().toLowerCase();
    final start = _searchStartDate;
    final end = _searchEndDate;

    setState(() {
      _searchActive = keyword.isNotEmpty || start != null || end != null;
      _searchResults = _allMessages.where((message) {
        final matchesKeyword =
            keyword.isEmpty || (message.text ?? '').toLowerCase().contains(keyword);
        final messageDay = DateTime(
          message.createdAt.year,
          message.createdAt.month,
          message.createdAt.day,
        );
        final matchesStart =
            start == null || !messageDay.isBefore(DateTime(start.year, start.month, start.day));
        final matchesEnd =
            end == null || !messageDay.isAfter(DateTime(end.year, end.month, end.day));
        return matchesKeyword && matchesStart && matchesEnd;
      }).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
  }

  /// Clears all search filters and restores the complete conversation history.
  void _clearFilters() {
    _searchKeywordController.clear();
    setState(() {
      _searchActive = false;
      _searchStartDate = null;
      _searchEndDate = null;
      _applyFilters();
    });
  }

  void _beginReply(SupportChatMessage message) {
    final thread = ref
        .read(supportChatControllerProvider(_target))
        .asData
        ?.value;
    if (_sending ||
        thread == null ||
        !thread.canSend ||
        !thread.messages.any((entry) => entry.id == message.id)) {
      return;
    }
    setState(() {
      _replyTo = SupportChatReplyQuote.fromMessage(message);
      _sendError = null;
    });
  }

  Future<bool> _previewUpload(SupportChatAttachmentDraft draft) async {
    final controller = _controller;
    final target = _target;
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SupportChatAttachmentPage(
          attachment: draft.details,
          load: () async => draft.bytes,
          onSend: (onProgress) async {
            if (!mounted || _target != target) {
              throw const SupportChatFailure(
                SupportChatFailureKind.sessionExpired,
                'This chat is no longer open.',
              );
            }
            setState(() => _sending = true);
            try {
              await controller.sendAttachment(draft, onProgress: onProgress);
            } finally {
              if (mounted) setState(() => _sending = false);
            }
          },
        ),
      ),
    );
    if (sent == true && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _latest());
    }
    return sent == true;
  }

  Future<void> _openAttachment(String id, SupportChatAttachment attachment) {
    final controller = _controller;
    return _openThenRecheck(
      () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => SupportChatAttachmentPage(
            attachment: attachment,
            load: () => controller.downloadAttachment(id, attachment),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final threadProvider = supportChatControllerProvider(_target);
    final thread = ref.watch(threadProvider);
    final escalation =
        widget.showEscalation && thread.hasValue && !thread.hasError
        ? ref.watch(supportChatEscalationProvider(_target))
        : null;
    final escalationStatus = escalation?.hasError == true
        ? null
        : escalation?.value?.status;
    final resolved = escalationStatus == SupportChatEscalationStatus.resolved;
    final hasActiveEscalation =
        escalationStatus == SupportChatEscalationStatus.escalated ||
        escalationStatus == SupportChatEscalationStatus.inProgress;
    final sharesReplyWithDietitian =
        _ownChat &&
        hasActiveEscalation &&
        (thread.value?.messages.any(
              (message) =>
                  message.fromDietitian && message.id == _replyTo?.messageId,
            ) ??
            false);
    ref.listen(threadProvider, (_, next) {
      final reply = _replyTo;
      if (reply == null) return;
      final data = next.asData?.value;
      if (next.hasError ||
          (data != null &&
              !data.messages.any((message) => message.id == reply.messageId))) {
        _replyTo = null;
      }
    });
    // When search is enabled, load the full conversation history once so
    // client-side keyword and date filtering can operate over every message.
    if (widget.searchEnabled &&
        _allMessages.isEmpty &&
        !_isLoadingAllMessages &&
        thread.asData != null) {
      unawaited(_loadAllMessages());
    }
    final outboxProvider = supportMessageQueueControllerProvider(
      widget.viewerId,
    );
    final outbox = _ownChat ? ref.watch(outboxProvider).value : null;
    if (_ownChat) {
      if (thread.asData?.value.canSend == true) {
        ref.watch(supportMessageQueueSyncProvider(widget.viewerId));
      }
      ref.listen(outboxProvider, (previous, next) {
        final confirmed = next.value?.confirmed;
        if (confirmed != null &&
            confirmed.id != previous?.value?.confirmed?.id) {
          _controller.showConfirmed(confirmed);
        }
      });
    }
    final pending = outbox?.entries ?? const <QueuedSupportMessage>[];
    Widget queuedRow(
      QueuedSupportMessage entry, {
      required bool canSend,
    }) => _QueuedMessage(
      key: ValueKey(entry.id),
      entry: entry,
      sending: outbox?.sending.contains(entry.id) ?? false,
      onRetry: canSend
          ? () =>
                _outboxAction(() => _sendQueued(entry.id), 'retry this message')
          : null,
      onRemove: () =>
          _outboxAction(() => _outbox.remove(entry.id), 'remove this message'),
    );
    final messageIds = {
      for (final message
          in thread.value?.messages ?? const <SupportChatMessage>[])
        message.id,
    };
    if (thread.asData != null) {
      _messageKeys.removeWhere((id, _) => !messageIds.contains(id));
      _checked.removeWhere((id) => !messageIds.contains(id));
      _scheduleReceipts();
    }
    return Scaffold(
      appBar: FitAppBar(
        title: widget.title,
        subtitle: MediaQuery.textScalerOf(context).scale(16) > 20
            ? null
            : _ownChat
            ? 'Your care team'
            : 'Client conversation',
        actions: [
          if (!_ownChat &&
              !widget.escalationOnly &&
              thread.hasValue &&
              !thread.hasError)
            AddFollowUp(widget.clientId, chat: true, compact: true),
          if (thread.asData?.value.canSend == true && widget.onAddPhoto != null)
            IconButton(
              key: _key('photo'),
              tooltip: 'Add a meal photo',
              onPressed: _sending
                  ? null
                  : () => _openThenRecheck(widget.onAddPhoto!),
              color: Theme.of(context).colorScheme.tertiary,
              icon: const Icon(LucideIcons.camera),
            ),
          IconButton(
            tooltip: 'Refresh chat',
            onPressed: _refreshes > 0 || _sending
                ? null
                : () => _refresh(fromToolbar: true),
            icon: _refreshFromToolbar
                ? const FitSpinner(semanticsLabel: 'Refreshing chat')
                : const Icon(LucideIcons.refreshCw, size: 20),
          ),
        ],
      ),
      body: FitPageBody(
        child: thread.when(
          skipLoadingOnRefresh: false,
          loading: () => const FitLoadingState(label: 'Loading messages'),
          error: (error, _) => pending.isEmpty
              ? _unavailable(error)
              : FitPageList(
                  children: [
                    _unavailable(error),
                    const SectionHeader(title: 'Outbox'),
                    for (final entry in pending.reversed)
                      queuedRow(entry, canSend: false),
                  ],
                ),
          data: (data) => LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                if (widget.showEscalation)
                  SupportChatEscalationActions(
                    target: _target,
                    client: _ownChat,
                    dietitian: widget.escalationOnly,
                    onChanged: _refresh,
                  ),
                if (widget.searchEnabled)
                  _SearchBar(
                    keywordController: _searchKeywordController,
                    startDate: _searchStartDate,
                    endDate: _searchEndDate,
                    isLoadingAll: _isLoadingAllMessages,
                    resultCount: _searchResults.length,
                    onKeywordChanged: (_) => _applyFilters(),
                    onStartDateChanged: (date) =>
                        setState(() => _searchStartDate = date),
                    onEndDateChanged: (date) =>
                        setState(() => _searchEndDate = date),
                    onClearFilters: _clearFilters,
                  ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SizedBox.expand(
                        key: _messagesViewport,
                        child: RefreshIndicator(
                          onRefresh: _refresh,
                          child: _Messages(
                            scroll: _scroll,
                            thread: data,
                            viewerId: widget.viewerId,
                            ownChat: _ownChat,
                            emptyKey: _key('empty'),
                            pending: [
                              for (final entry in pending)
                                if (!messageIds.contains(entry.serverMessageId))
                                  queuedRow(entry, canSend: data.canSend),
                              if (_sendingText case final sending?)
                                _SendingMessage(
                                  text: sending.text,
                                  replyTo: sending.replyTo,
                                ),
                            ],
                            messageKey: (id) =>
                                _messageKeys.putIfAbsent(id, GlobalKey.new),
                            seen: _seen,
                            onLoadOlder: _controller.loadOlder,
                            onOpenAttachment: _openAttachment,
                            loadAttachment: _refreshes == 0 && data.canSend
                                ? _controller.downloadAttachment
                                : null,
                            onReply:
                                !widget.readOnly &&
                                data.canSend &&
                                    (!widget.escalationOnly ||
                                        hasActiveEscalation) &&
                                    !_sending
                                ? _beginReply
                                : null,
                            readOnly: widget.readOnly,
                            searchResults:
                                widget.searchEnabled && _searchActive
                                    ? _searchResults
                                    : null,
                            systemEvents: data.systemEvents,
                            onOpenPhoto: (recordId) {
                              if (widget.onOpenPhoto case final open?) {
                                unawaited(
                                  _openThenRecheck(() => open(recordId)),
                                );
                              }
                            },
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
                  child: _footer(
                    context,
                    canSend:
                        !widget.readOnly &&
                        data.canSend &&
                        (!widget.escalationOnly || hasActiveEscalation),
                    resolved: resolved,
                    sharesReplyWithDietitian: sharesReplyWithDietitian,
                    readOnly: widget.readOnly,
                  ),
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
      title:
          kind == SupportChatFailureKind.accessDenied &&
              !_ownChat &&
              !widget.escalationOnly
          ? SupportChatScreenText.staffUnavailableTitle
          : 'This chat is not available',
      message:
          widget.escalationOnly && kind == SupportChatFailureKind.accessDenied
          ? 'This concern is unavailable. Check the current assignment and the client’s sharing settings.'
          : friendlyErrorMessage(error, action: 'load this chat'),
      onRetry: () => ref.invalidate(supportChatControllerProvider(_target)),
    );
  }

  Widget _footer(
    BuildContext context, {
    required bool canSend,
    required bool resolved,
    required bool sharesReplyWithDietitian,
    required bool readOnly,
  }) {
    if (readOnly) {
      // Read-only history: no composer, no sharing-off notice.
      return const SizedBox.shrink();
    }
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
              padding: const EdgeInsets.all(AppSpacing.compactInset),
              child: canSend
                  ? SupportChatComposer(
                      key: ValueKey(_target),
                      text: _text,
                      ownChat: _ownChat,
                      textOnly: widget.escalationOnly,
                      sharesReplyWithDietitian: sharesReplyWithDietitian,
                      viewerId: widget.viewerId,
                      sending: _sending,
                      sendError: _sendError,
                      onSend: _send,
                      onPreviewAttachment: _previewUpload,
                      replyTo: _replyTo,
                      onClearReply: () => setState(() => _replyTo = null),
                    )
                  : widget.escalationOnly
                  ? Text(
                      resolved
                          ? 'This escalation has been resolved.'
                          : 'Checking escalation status…',
                    )
                  : _sharingOff(context),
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

/// One entry in the combined message + system-event timeline.
class _TimelineEntry {
  const _TimelineEntry({
    required this.timestamp,
    this.message,
    this.event,
  });
  final DateTime timestamp;
  final SupportChatMessage? message;
  final SupportChatEscalationAudit? event;

  bool get isSystemEvent => event != null;
}

/// The display timestamp for a system event: the resolution time if the
/// conversation was resolved, otherwise the escalation time.
DateTime _systemEventTimestamp(SupportChatEscalationAudit event) =>
    event.resolvedAt ?? event.escalatedAt;

class _Messages extends StatelessWidget {
  final ScrollController scroll;
  const _Messages({
    required this.scroll,
    required this.thread,
    required this.viewerId,
    required this.ownChat,
    required this.emptyKey,
    required this.pending,
    required this.messageKey,
    required this.seen,
    required this.onLoadOlder,
    required this.onOpenPhoto,
    required this.onOpenAttachment,
    required this.loadAttachment,
    required this.onReply,
    required this.readOnly,
    this.searchResults,
    this.systemEvents = const <SupportChatEscalationAudit>[],
  });

  final SupportChatThread thread;
  final String viewerId;
  final bool ownChat;
  final Key emptyKey;
  final List<Widget> pending;
  final GlobalKey Function(String) messageKey;
  final Set<String> seen;
  final VoidCallback onLoadOlder;
  final ValueChanged<String> onOpenPhoto;
  final void Function(String, SupportChatAttachment) onOpenAttachment;
  final Future<Uint8List> Function(String, SupportChatAttachment)?
  loadAttachment;
  final ValueChanged<SupportChatMessage>? onReply;
  final bool readOnly;

  /// When provided, these filtered results are displayed instead of
  /// `thread.messages`, and pagination is hidden.
  final List<SupportChatMessage>? searchResults;

  /// Escalation and resolution events interleaved with messages in the
  /// conversation timeline.
  final List<SupportChatEscalationAudit> systemEvents;

  @override
  Widget build(BuildContext context) {
    final messages = searchResults ?? thread.messages;
    final hasOlder = searchResults == null && thread.nextBefore != null;

    // Build a combined timeline of messages and system events, sorted
    // chronologically (oldest first).
    final timeline = <_TimelineEntry>[];
    for (final message in messages) {
      timeline.add(_TimelineEntry(
        timestamp: message.createdAt,
        message: message,
      ));
    }
    for (final event in systemEvents) {
      timeline.add(_TimelineEntry(
        timestamp: _systemEventTimestamp(event),
        event: event,
      ));
    }
    timeline.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    if (timeline.isEmpty && pending.isEmpty && !hasOlder) {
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
    // Reversed, so the list opens at the newest item, at the bottom, and
    // "Load older messages" sits above the oldest one.
    return ListView.builder(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      reverse: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      itemCount: pending.length + timeline.length + (hasOlder ? 1 : 0),
      itemBuilder: (context, position) {
        if (position < pending.length) {
          return pending[pending.length - position - 1];
        }
        final index = position - pending.length;
        if (index == timeline.length) return _older();
        final entry = timeline[timeline.length - 1 - index];
        final previous = index + 1 < timeline.length
            ? timeline[timeline.length - 2 - index]
            : null;
        final day = entry.timestamp.toLocal();
        final startsDay =
            previous == null ||
            !DateUtils.isSameDay(previous.timestamp.toLocal(), day);
        // Use the reversed timeline index combined with the message/event ID
        // as the key. Both IDs are UUIDs (guaranteed unique), but the index
        // eliminates any theoretical duplicate-key risk from the timestamp
        // fallback.
        final entryKey = '${timeline.length - 1 - index}-${entry.message?.id ?? entry.event?.id}';
        return Column(
          key: ValueKey(entryKey),
          children: [
            if (startsDay) _DayMarker(day),
            if (entry.isSystemEvent && entry.event != null)
              _SystemEvent(event: entry.event!),
            if (entry.message != null)
              _Bubble(
                key: messageKey(entry.message!.id),
                seen: entry.message!.seenByRecipient ||
                    seen.contains(entry.message!.id),
                grouped: false,
                message: entry.message!,
                own: entry.message!.senderId == viewerId,
                onOpenPhoto: onOpenPhoto,
                onOpenAttachment: onOpenAttachment,
                loadAttachment: loadAttachment,
                onReply:
                    readOnly ? null : (onReply == null ? null : () => onReply!(entry.message!)),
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

class _SendingMessage extends StatelessWidget {
  const _SendingMessage({required this.text, this.replyTo});

  final String text;
  final SupportChatReplyQuote? replyTo;

  @override
  Widget build(BuildContext context) {
    final foreground = Theme.of(context).colorScheme.onTertiaryContainer;
    return _MessageBubble(
      own: true,
      compact: true,
      topGap: AppSpacing.sm,
      onActions: () => _showMessageActions(context, {
        _MessageAction.copy: () => _copyMessage(context, text),
        _MessageAction.select: () => _selectMessageText(context, text),
      }),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xxs,
        children: [
          if (replyTo case final quote?) SupportChatQuote(quote: quote),
          _MessageText(
            text: text,
            color: foreground,
            trailing: Tooltip(
              message: 'Sending message',
              child: Icon(
                LucideIcons.clock,
                size: AppSizes.iconSmall,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueuedMessage extends StatelessWidget {
  const _QueuedMessage({
    required this.entry,
    required this.sending,
    required this.onRetry,
    required this.onRemove,
    super.key,
  });

  final QueuedSupportMessage entry;
  final bool sending;
  final VoidCallback? onRetry;
  final VoidCallback onRemove;

  Future<void> _confirmRemoval(BuildContext context) async {
    final confirmed = await confirmAction(
      context,
      title: 'Remove unsent message?',
      message: 'This removes the message from your outbox.',
      confirmLabel: 'Remove message',
      destructive: true,
    );
    if (context.mounted && confirmed) onRemove();
  }

  @override
  Widget build(BuildContext context) {
    if (sending) return _SendingMessage(text: entry.text);
    final failed = entry.state == SupportMessageDeliveryState.failed;
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onTertiaryContainer;
    return _MessageBubble(
      own: true,
      compact: true,
      topGap: AppSpacing.sm,
      onActions: () => _showMessageActions(context, {
        _MessageAction.copy: () => _copyMessage(context, entry.text),
        _MessageAction.select: () => _selectMessageText(context, entry.text),
        _MessageAction.retry: ?onRetry,
        _MessageAction.remove: () => _confirmRemoval(context),
      }),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xxs,
        children: [
          _MessageText(text: entry.text, color: foreground),
          Text(
            failed ? 'Could not send' : 'Waiting for connection',
            style: theme.textTheme.labelMedium?.copyWith(color: foreground),
          ),
          if (entry.error case final error?) FitErrorText(error),
          Wrap(
            spacing: AppSpacing.xxs,
            children: [
              if (onRetry != null)
                TextButton(onPressed: onRetry, child: const Text('Retry')),
              TextButton(onPressed: onRemove, child: const Text('Remove')),
            ],
          ),
        ],
      ),
    );
  }
}

/// A system-generated event (escalation or resolution) shown within the
/// conversation timeline. Visually distinct from ordinary messages.
class _SystemEvent extends StatelessWidget {
  const _SystemEvent({required this.event});

  final SupportChatEscalationAudit event;

  String get _actorName {
    if (event.status == SupportChatEscalationStatus.resolved &&
        event.resolvedByUid != null) {
      return 'Dietitian (${event.resolvedByUid})';
    }
    return 'Staff (${event.escalatingStaffUid})';
  }

  String get _detail {
    if (event.status == SupportChatEscalationStatus.resolved &&
        event.resolutionSummary != null) {
      return event.resolutionSummary!;
    }
    if (event.reason.isNotEmpty) {
      return event.reason;
    }
    return '';
  }

  DateTime get _displayTime => event.resolvedAt ?? event.escalatedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = event.status;
    final tone = supportChatEscalationStatusTone(status);
    final label = supportChatEscalationStatusLabel(status);
    final icon = supportChatEscalationStatusIcon(status);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            decoration: BoxDecoration(
              color: tone == FitTone.success
                  ? colors.tertiaryContainer.withValues(alpha: .3)
                  : colors.surfaceContainerHighest,
              borderRadius: AppRadius.large,
              border: Border.all(
                color: tone == FitTone.success
                    ? colors.tertiary.withValues(alpha: .3)
                    : colors.outlineVariant,
                width: 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xs,
                children: [
                  Row(
                    spacing: AppSpacing.sm,
                    children: [
                      Icon(icon, size: AppSizes.iconSmall, color: colors.onSurfaceVariant),
                      StatusChip(
                        label: label,
                        tone: tone,
                        icon: icon,
                      ),
                      const Spacer(),
                      Text(
                        _formatTime(context, _displayTime),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (_actorName.isNotEmpty) ...[
                    Text(
                      _actorName,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ],
                  if (_detail.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      _detail,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(BuildContext context, DateTime dateTime) {
    final local = dateTime.toLocal();
    final now = DateTime.now();
    final format = MaterialLocalizations.of(context);
    if (DateUtils.isSameDay(local, now)) {
      return format.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
    }
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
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
            borderRadius: AppRadius.field,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.compactVertical,
            ),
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
    super.key,
    required this.seen,
    required this.grouped,
    required this.message,
    required this.own,
    required this.onOpenPhoto,
    required this.onOpenAttachment,
    required this.loadAttachment,
    required this.onReply,
  });

  final bool seen;
  final bool grouped;
  final SupportChatMessage message;
  final bool own;
  final ValueChanged<String> onOpenPhoto;
  final void Function(String, SupportChatAttachment) onOpenAttachment;
  final Future<Uint8List> Function(String, SupportChatAttachment)?
  loadAttachment;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = own ? colors.onTertiaryContainer : colors.onSurface;
    final sender = own
        ? 'You'
        : message.fromClient
        ? message.senderName
        : '${message.senderName} · ${message.fromDietitian ? 'Dietitian' : 'Staff'}';
    final time = DateFormat.jm().format(message.createdAt.toLocal());
    final text = message.text;
    final receipt = own
        ? Tooltip(
            message: seen ? 'Seen' : 'Sent',
            child: Icon(
              seen ? Icons.done_all_rounded : Icons.done_rounded,
              size: AppSizes.iconSmall,
              color: seen ? colors.tertiary : foreground,
            ),
          )
        : null;
    return _MessageBubble(
      own: own,
      compact: text != null,
      topGap: grouped ? AppSpacing.grouped : AppSpacing.md,
      onReply: onReply,
      onActions: () => _showMessageActions(context, {
        _MessageAction.reply: ?onReply,
        if (text != null) ...{
          _MessageAction.copy: () => _copyMessage(context, text),
          _MessageAction.select: () => _selectMessageText(context, text),
        },
        if (message.attachment case final attachment?)
          _MessageAction.attachment: () =>
              onOpenAttachment(message.id, attachment),
        if (message.photoRecordId case final recordId?)
          _MessageAction.mealPhoto: () => onOpenPhoto(recordId),
      }),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xxs,
        children: [
          if (!grouped && (text == null || !own))
            Text(
              text == null ? '$sender · $time' : sender,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: own ? colors.tertiary : colors.secondary,
              ),
            ),
          if (message.replyTo case final quote?) SupportChatQuote(quote: quote),
          if (text != null)
            _MessageText(
              text: text,
              color: foreground,
              semanticsLabel: own || grouped ? '$sender. $text' : null,
              trailing: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.xxs,
                children: [
                  Text(
                    time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: own ? colors.tertiary : colors.secondary,
                    ),
                  ),
                  ?receipt,
                ],
              ),
            ),
          if (message.attachment case final attachment?)
            if (attachment.isImage && loadAttachment != null)
              SupportChatInlinePhoto(
                fileName: attachment.fileName,
                load: () => loadAttachment!(message.id, attachment),
                onOpen: () => onOpenAttachment(message.id, attachment),
              )
            else
              SupportChatFileCard(
                attachment: attachment,
                onOpen: () => onOpenAttachment(message.id, attachment),
              ),
          if (message.photoRecordId case final recordId?)
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: own
                    ? colors.surface
                    : colors.tertiaryContainer,
                foregroundColor: colors.onTertiaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              ),
              onPressed: () => onOpenPhoto(recordId),
              icon: const Icon(LucideIcons.image),
              label: const Text('View meal photo'),
            ),
          if (text == null && receipt != null)
            Align(alignment: AlignmentDirectional.centerEnd, child: receipt),
        ],
      ),
    );
  }
}

class _MessageText extends StatelessWidget {
  const _MessageText({
    required this.text,
    required this.color,
    this.semanticsLabel,
    this.trailing,
  });

  final String text;
  final Color color;
  final String? semanticsLabel;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.end,
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.grouped,
    children: [
      Text(
        text,
        semanticsLabel: semanticsLabel,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: color),
      ),
      ?trailing,
    ],
  );
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.own,
    required this.compact,
    required this.topGap,
    required this.child,
    required this.onActions,
    this.onReply,
  });

  final bool own;
  final bool compact;
  final double topGap;
  final Widget child;
  final VoidCallback? onReply;
  final VoidCallback onActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: topGap, bottom: AppSpacing.hairline),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final surface = Container(
            constraints: BoxConstraints(
              maxWidth: (constraints.maxWidth * .88).clamp(0.0, 480.0),
            ),
            decoration: BoxDecoration(
              color: own
                  ? colors.tertiaryContainer
                  : theme.cardTheme.color ?? colors.surface,
              border: own ? null : Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadiusDirectional.only(
                topStart: AppRadius.chatBubbleCorner,
                topEnd: AppRadius.chatBubbleCorner,
                bottomStart: own
                    ? AppRadius.chatBubbleCorner
                    : AppRadius.chatBubbleTail,
                bottomEnd: own
                    ? AppRadius.chatBubbleTail
                    : AppRadius.chatBubbleCorner,
              ),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? AppSpacing.md : AppSpacing.detailInset,
              vertical: compact ? AppSpacing.sm : AppSpacing.compactInset,
            ),
            child: child,
          );
          final bubble = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: onActions,
            onSecondaryTap: onActions,
            child: surface,
          );
          return Align(
            alignment: own
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: onReply == null
                ? bubble
                : SupportChatSwipeReply(onReply: onReply!, child: bubble),
          );
        },
      ),
    );
  }
}

enum _MessageAction {
  reply('Reply', Icons.reply_rounded),
  copy('Copy message', Icons.copy_rounded),
  select('Select text', Icons.text_fields_rounded),
  attachment('Open attachment', Icons.attach_file_rounded),
  mealPhoto('Open meal photo', Icons.photo_outlined),
  retry('Retry send', Icons.refresh_rounded),
  remove('Remove unsent message', Icons.delete_outline_rounded, FitTone.danger);

  const _MessageAction(this.label, this.icon, [this.tone = FitTone.brand]);
  final String label;
  final IconData icon;
  final FitTone tone;
}

Future<void> _showMessageActions(
  BuildContext context,
  Map<_MessageAction, VoidCallback> actions,
) async {
  if (actions.isEmpty) return;
  FocusScope.of(context).unfocus();
  final action = await showFitSheet<_MessageAction>(
    context,
    builder: (context) => FitSheetBody(
      title: 'Message actions',
      children: [
        for (final action in actions.keys)
          FitSettingsTile(
            icon: action.icon,
            title: action.label,
            tone: action.tone,
            onTap: () => Navigator.pop(context, action),
          ),
      ],
    ),
  );
  if (context.mounted) actions[action]?.call();
}

Future<void> _copyMessage(BuildContext context, String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showMessage('Message copied.');
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'copy this message'),
        tone: FitTone.danger,
      );
    }
  }
}

Future<void> _selectMessageText(BuildContext context, String text) =>
    showFitSheet<void>(
      context,
      builder: (_) =>
          FitSheetBody(title: 'Select text', children: [SelectableText(text)]),
    );

/// Search bar for filtering conversation history by keyword and date range.
///
/// Only rendered when [SupportChatThreadView.searchEnabled] is true.
class _SearchBar extends ConsumerWidget {
  const _SearchBar({
    required this.keywordController,
    required this.startDate,
    required this.endDate,
    required this.isLoadingAll,
    required this.resultCount,
    required this.onKeywordChanged,
    required this.onStartDateChanged,
    required this.onEndDateChanged,
    required this.onClearFilters,
  });

  final TextEditingController keywordController;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool isLoadingAll;
  final int resultCount;
  final ValueChanged<String> onKeywordChanged;
  final ValueChanged<DateTime?> onStartDateChanged;
  final ValueChanged<DateTime?> onEndDateChanged;
  final VoidCallback onClearFilters;

  String _formatDate(DateTime? date) {
    if (date == null) return 'Start date';
    return DateFormat.yMMMd().format(date);
  }

  String _formatEndDate(DateTime? date) {
    if (date == null) return 'End date';
    return DateFormat.yMMMd().format(date);
  }

  Future<void> _pickDate(BuildContext context, bool isStart) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (isStart ? startDate : endDate) ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      if (isStart) {
        onStartDateChanged(picked);
      } else {
        onEndDateChanged(picked);
      }
    }
  }

  bool get hasFilters =>
      keywordController.text.trim().isNotEmpty ||
      startDate != null ||
      endDate != null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      color: colors.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          Row(
            children: [
              Icon(Icons.search_rounded, color: colors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Search conversation history',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isLoadingAll)
                const FitSpinner(size: AppSpacing.sm),
            ],
          ),
          if (isLoadingAll)
            FitLoadingState(
              label: 'Loading conversation history for search',
            ),
          if (!isLoadingAll) ...[
            TextField(
              controller: keywordController,
              onChanged: onKeywordChanged,
              decoration: InputDecoration(
                hintText: 'Keyword in message content',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon:
                    keywordController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              keywordController.clear();
                              onKeywordChanged('');
                            },
                          )
                        : null,
                border: OutlineInputBorder(
                  borderRadius: AppRadius.field,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.md,
                ),
              ),
            ),
            Row(
              spacing: AppSpacing.md,
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(context, true),
                    icon: const Icon(Icons.calendar_today_rounded, size: 18),
                    label: Text(_formatDate(startDate)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.md,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(context, false),
                    icon: const Icon(Icons.calendar_today_rounded, size: 18),
                    label: Text(_formatEndDate(endDate)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.md,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (hasFilters)
              Row(
                children: [
                  TextButton.icon(
                    onPressed: onClearFilters,
                    icon: const Icon(Icons.filter_alt_off_rounded),
                    label: const Text('Clear filters'),
                  ),
                  const Spacer(),
                  Text(
                    '$resultCount result${resultCount == 1 ? '' : 's'} found',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
