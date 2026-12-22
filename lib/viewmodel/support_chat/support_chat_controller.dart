import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/support_chat_attachment_draft.dart';
import '../../model/support_chat/support_chat_message.dart';
import '../../repo/support_chat/support_chat_repository.dart';

typedef SupportChatTarget = ({String clientId, String viewerId});
typedef SupportChatThread = ({
  List<SupportChatMessage> messages,
  String? nextBefore,

  /// False only for a client whose Share Support Chat is off: they can still
  /// read. Staff who may not send cannot read either.
  bool canSend,
  bool loadingOlder,
  Object? olderError,
});

final supportChatControllerProvider = AsyncNotifierProvider.autoDispose
    .family<SupportChatController, SupportChatThread, SupportChatTarget>(
      SupportChatController.new,
      retry: (_, _) => null,
    );

final staffChatUnreadProvider = FutureProvider.autoDispose
    .family<Set<String>, ({String viewerId, String clientIds})>(
      (ref, target) => ref
          .watch(supportChatRepositoryProvider)
          .staffUnread(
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

  SupportChatRepository get _repository =>
      ref.read(supportChatRepositoryProvider);

  bool get _ownChat => _target.clientId == _target.viewerId;

  @override
  Future<SupportChatThread> build() {
    _latestRefresh++;
    _shownThread++;
    return _newest();
  }

  Future<SupportChatThread> _newest() async {
    var canSend = true;
    if (_ownChat) {
      // Only a client can read without being able to send.
      final access = await _repository.access(
        _target.clientId,
        viewerId: _target.viewerId,
      );
      if (!access.unlocked) throw supportChatLocked(ownChat: true);
      canSend = access.canSend;
    }
    final page = await _repository.history(
      _target.clientId,
      viewerId: _target.viewerId,
    );
    return (
      messages: page.messages,
      nextBefore: page.nextBefore,
      canSend: canSend,
      loadingOlder: false,
      olderError: null,
    );
  }

  /// Replaces the thread with the newest page, so messages the client no
  /// longer shares are never kept on screen. Keeps the shown messages and
  /// throws when the refresh fails for a passing reason, unless
  /// [hideOnFailure] says they may stay only if access is confirmed.
  Future<void> refresh({bool hideOnFailure = false}) async {
    final request = ++_latestRefresh;
    try {
      final thread = await _newest();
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
    final seen = {for (final message in latest.messages) message.id};
    state = AsyncData((
      messages: [
        ...?page?.messages.where((message) => seen.add(message.id)),
        ...latest.messages,
      ],
      nextBefore: page == null ? cursor : page.nextBefore,
      canSend: latest.canSend,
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
  }) => _send(
    () => _repository.send(
      _target.clientId,
      viewerId: _target.viewerId,
      text: text,
      requestId: requestId,
      replyToMessageId: replyToMessageId,
    ),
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
  }) async {
    try {
      return await _repository.syncReceipts(
        _target.clientId,
        viewerId: _target.viewerId,
        read: read,
        outgoing: outgoing,
        checkForNewMessages: checkForNewMessages,
        latestMessageId: latestMessageId,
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

  Future<void> _send(Future<SupportChatMessage> Function() submit) async {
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
    canSend: canSend ?? thread.canSend,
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
        SupportChatFailureKind.other => false,
      };
}
