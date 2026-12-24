import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/staff_chat_summary.dart';
import '../../model/support_chat/support_chat_attachment_draft.dart';
import '../../model/support_chat/support_chat_message.dart';
import '../../repo/support_chat/support_chat_repository.dart';

typedef SupportChatTarget = ({String clientId, String viewerId});
typedef SupportChatThread = ({
  List<SupportChatMessage> messages,
  String? nextBefore,
  int visibilityRevision,

  /// False only for a client whose Share Support Chat is off: they can still
  /// read. Staff who may not send cannot read either.
  bool canSend,

  /// The client must agree to the current wording before their dietitian sees
  /// anything (client only).
  bool consentUpdateRequired,
  bool loadingOlder,
  Object? olderError,
});

final supportChatControllerProvider = AsyncNotifierProvider.autoDispose
    .family<SupportChatController, SupportChatThread, SupportChatTarget>(
      SupportChatController.new,
      retry: (_, _) => null,
    );

final staffChatInboxProvider = FutureProvider.autoDispose
    .family<
      Map<String, StaffChatSummary>,
      ({String viewerId, String clientIds})
    >(
      (ref, target) => ref
          .watch(supportChatRepositoryProvider)
          .staffInbox(
            viewerId: target.viewerId,
            clientIds: target.clientIds.split(','),
          ),
      retry: (_, _) => null,
    );

/// One open conversation for the client or an assigned staff member.
/// The visible thread checks for updates without reading history repeatedly.
class SupportChatController extends AsyncNotifier<SupportChatThread> {
  SupportChatController(this._target);

  final SupportChatTarget _target;

  /// Counts refreshes started: only the latest one may change the thread.
  int _latestRefresh = 0;

  /// Counts the threads shown: an older page fits only the thread whose
  /// cursor asked for it.
  int _shownThread = 0;
  int _loadedPages = 1;

  SupportChatRepository get _repository =>
      ref.read(supportChatRepositoryProvider);

  bool get _ownChat => _target.clientId == _target.viewerId;

  @override
  Future<SupportChatThread> build() {
    _latestRefresh++;
    _shownThread++;
    _loadedPages = 1;
    return _newest();
  }

  Future<SupportChatThread> _newest({int pageCount = 1}) async {
    final repository = _repository;
    var canSend = true;
    var consentUpdateRequired = false;
    if (_ownChat) {
      // Only a client can read without being able to send.
      final access = await repository.access(
        _target.clientId,
        viewerId: _target.viewerId,
      );
      if (!access.unlocked) throw supportChatLocked(ownChat: true);
      canSend = access.canSend;
      consentUpdateRequired = access.consentUpdateRequired;
    }
    final first = await repository.history(
      _target.clientId,
      viewerId: _target.viewerId,
    );
    var messages = first.messages;
    var before = first.nextBefore;
    final seen = {for (final message in messages) message.id};
    for (var index = 1; index < pageCount && before != null; index++) {
      if (!ref.mounted) break;
      final older = await repository.history(
        _target.clientId,
        viewerId: _target.viewerId,
        before: before,
      );
      if (older.visibilityRevision != first.visibilityRevision) {
        return _newest();
      }
      messages = [
        ...older.messages.where((message) => seen.add(message.id)),
        ...messages,
      ];
      before = older.nextBefore;
    }
    return (
      messages: messages,
      nextBefore: before,
      visibilityRevision: first.visibilityRevision,
      canSend: canSend,
      consentUpdateRequired: consentUpdateRequired,
      loadingOlder: false,
      olderError: null,
    );
  }

  /// Revalidates the newest page and the loaded depth, so older messages stay
  /// available while messages the client no longer shares are removed. Keeps
  /// the shown messages and
  /// throws when the refresh fails for a passing reason, unless
  /// [hideOnFailure] says they may stay only if access is confirmed.
  Future<void> refresh({bool hideOnFailure = false}) async {
    final request = ++_latestRefresh;
    try {
      final thread = await _newest(pageCount: _loadedPages);
      if (!ref.mounted || request != _latestRefresh) return;
      _shownThread++;
      state = AsyncData(thread);
    } catch (error, stack) {
      if (!ref.mounted || request != _latestRefresh) return;
      if (hideOnFailure || state.asData == null || _endsAccess(error)) {
        _shownThread++;
        state = AsyncError(error, stack);
      } else {
        rethrow;
      }
    }
  }

  Future<void> loadOlder() async {
    final current = state.asData?.value;
    final cursor = current?.nextBefore;
    if (current == null || cursor == null || current.loadingOlder) return;
    final shown = _shownThread;
    state = AsyncData(_with(current, loadingOlder: true));
    SupportChatPage? page;
    Object? failure;
    StackTrace? trace;
    try {
      page = await _repository.history(
        _target.clientId,
        viewerId: _target.viewerId,
        before: cursor,
      );
    } catch (error, stack) {
      failure = error;
      trace = stack;
    }
    if (!ref.mounted) return;
    // A refresh meanwhile replaced the thread; this page no longer fits it.
    final latest = state.asData?.value;
    if (shown != _shownThread || latest == null) return;
    if (failure != null && _endsAccess(failure)) {
      _shownThread++;
      state = AsyncError(failure, trace!);
      return;
    }
    if (page != null && page.visibilityRevision != latest.visibilityRevision) {
      state = AsyncData(_with(latest, loadingOlder: false));
      await refresh(hideOnFailure: true);
      return;
    }
    final seen = {for (final message in latest.messages) message.id};
    if (page != null) _loadedPages++;
    state = AsyncData((
      messages: [
        ...?page?.messages.where((message) => seen.add(message.id)),
        ...latest.messages,
      ],
      nextBefore: page == null ? cursor : page.nextBefore,
      visibilityRevision: latest.visibilityRevision,
      canSend: latest.canSend,
      consentUpdateRequired: latest.consentUpdateRequired,
      loadingOlder: false,
      olderError: failure,
    ));
  }

  /// Sends [text] once. Throws when the server did not confirm it; the same
  /// [requestId] can then be used again for the same text.
  Future<void> send(
    String text, {
    required String requestId,
    String? replyToMessageId,
    void Function()? onConfirmed,
  }) => _send(
    () => _repository.send(
      _target.clientId,
      viewerId: _target.viewerId,
      text: text,
      requestId: requestId,
      replyToMessageId: replyToMessageId,
    ),
    onConfirmed: onConfirmed,
  );

  Future<void> sendAttachment(
    SupportChatAttachmentDraft draft, {
    required void Function(double) onProgress,
  }) => _send(
    () => _repository.sendAttachment(
      _target.clientId,
      viewerId: _target.viewerId,
      draft: draft,
      onProgress: onProgress,
    ),
  );

  Future<SupportChatReceipts> syncReceipts({
    required List<String> read,
    required List<String> outgoing,
    bool checkForNewMessages = false,
    String? latestMessageId,
    int? visibilityRevision,
  }) async {
    try {
      return await _repository.syncReceipts(
        _target.clientId,
        viewerId: _target.viewerId,
        read: read,
        outgoing: outgoing,
        checkForNewMessages: checkForNewMessages,
        latestMessageId: latestMessageId,
        visibilityRevision: visibilityRevision,
      );
    } catch (error, stack) {
      if (ref.mounted && _endsAccess(error)) {
        _latestRefresh++;
        _shownThread++;
        state = AsyncError(error, stack);
      }
      rethrow;
    }
  }

  Future<void> deleteMessage(
    String messageId, {
    required bool forEveryone,
  }) async {
    try {
      await _repository.deleteMessage(
        _target.clientId,
        viewerId: _target.viewerId,
        messageId: messageId,
        forEveryone: forEveryone,
      );
    } catch (error, stack) {
      reportSendFailure(error, stack);
      rethrow;
    }
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    _shownThread++;
    state = AsyncData(
      _with(
        current,
        messages: [
          for (final message in current.messages)
            if (message.id != messageId)
              message.replyTo?.messageId == messageId
                  ? message.withoutQuote()
                  : message,
        ],
        loadingOlder: false,
      ),
    );
    try {
      await refresh();
    } catch (_) {
      // The deletion was confirmed and the local thread already reflects it.
    }
  }

  Future<Uint8List> downloadAttachment(
    String id,
    SupportChatAttachment attachment,
  ) => _repository.downloadAttachment(
    _target.clientId,
    viewerId: _target.viewerId,
    messageId: id,
    attachment: attachment,
  );

  void showConfirmed(SupportChatMessage message) {
    final current = state.asData?.value;
    if (current == null ||
        current.messages.any((item) => item.id == message.id)) {
      return;
    }
    state = AsyncData(_with(current, messages: [...current.messages, message]));
  }

  Future<void> _send(
    Future<SupportChatMessage> Function() submit, {
    void Function()? onConfirmed,
  }) async {
    final SupportChatMessage sent;
    try {
      sent = await submit();
    } catch (error, stack) {
      reportSendFailure(error, stack);
      rethrow;
    }
    if (!ref.mounted) return;
    // Saved: show it at once, whatever happens to the refresh below.
    showConfirmed(sent);
    onConfirmed?.call();
    try {
      await refresh();
    } catch (_) {
      // The message is saved and shown; the next refresh catches up.
    }
  }

  void reportSendFailure(Object error, [StackTrace? stack]) {
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (_endsAccess(error)) {
      _latestRefresh++;
      _shownThread++;
      state = AsyncError(error, stack ?? StackTrace.current);
    } else if (current != null &&
        error is SupportChatFailure &&
        error.kind == SupportChatFailureKind.sharingOff) {
      state = AsyncData(_with(current, canSend: false));
    }
  }

  static SupportChatThread _with(
    SupportChatThread thread, {
    List<SupportChatMessage>? messages,
    bool? canSend,
    bool? loadingOlder,
  }) => (
    messages: messages ?? thread.messages,
    nextBefore: thread.nextBefore,
    visibilityRevision: thread.visibilityRevision,
    canSend: canSend ?? thread.canSend,
    consentUpdateRequired: thread.consentUpdateRequired,
    loadingOlder: loadingOlder ?? thread.loadingOlder,
    olderError: loadingOlder == true ? null : thread.olderError,
  );

  static bool _endsAccess(Object error) =>
      error is SupportChatFailure &&
      switch (error.kind) {
        SupportChatFailureKind.locked ||
        SupportChatFailureKind.accessDenied ||
        SupportChatFailureKind.sessionExpired => true,
        SupportChatFailureKind.sharingOff ||
        SupportChatFailureKind.messageAlreadySeen ||
        SupportChatFailureKind.messageRemoved ||
        SupportChatFailureKind.escalationFailed ||
        SupportChatFailureKind.other => false,
      };
}
