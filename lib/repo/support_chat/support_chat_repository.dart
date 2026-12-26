import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/shared/support_chat_text.dart';
import '../../model/support_chat/staff_chat_summary.dart';
import '../../model/support_chat/support_chat_attachment_draft.dart';
import '../../model/support_chat/support_chat_message.dart';
import '../../model/support_chat/support_chat_escalation.dart';
import '../../model/support_chat/support_chat_escalation_audit.dart';
import '../shared/api_client.dart';
import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';

final supportChatRepositoryProvider = Provider<SupportChatRepository>(
  (ref) => SupportChatRepository(ref.watch(apiClientProvider).dio),
);

/// The Support Chat API, for the client and their assigned staff. The server
/// checks the reader, the care team, the client's consent and the unlock on
/// every request and audits reads of message content.
class SupportChatRepository {
  SupportChatRepository(this._dio);

  final Dio _dio;

  /// Whether the chat is open, and whether this reader may send now.
  Future<SupportChatAccess> access(
    String clientId, {
    required String viewerId,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.get<Object?>(
      _path(clientId),
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final state = _data(response.data)['support_chat'];
    return switch (state) {
      {'status': 'locked'} => (
        unlocked: false,
        canSend: false,
        consentUpdateRequired: false,
      ),
      {'status': 'unlocked', 'can_send': final bool canSend} => (
        unlocked: true,
        canSend: canSend,
        consentUpdateRequired: state['consent_update_required'] == true,
      ),
      _ => throw const FormatException('Invalid Support Chat state.'),
    };
  }, action: 'load this chat');

  /// The newest messages, or the ones before the [before] cursor.
  Future<SupportChatPage> history(
    String clientId, {
    required String viewerId,
    String? before,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.get<Object?>(
      '${_path(clientId)}/messages',
      queryParameters: {
        'limit': '50',
        'include_attachments': 'true',
        'before': ?before,
      },
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final data = _data(response.data);
    final messages = data['messages'];
    final next = data['next_before'];
    final revision = data['visibility_revision'] ?? 0;
    if (messages is! List ||
        revision is! int ||
        revision < 0 ||
        (next != null && (next is! String || next == before))) {
      throw const FormatException('Invalid Support Chat page.');
    }
    return (
      messages: List<SupportChatMessage>.unmodifiable(
        messages.map(SupportChatMessage.fromJson),
      ),
      nextBefore: next as String?,
      visibilityRevision: revision,
    );
  }, action: 'load this chat');

  /// Pass the same [requestId] again to safely retry the same text.
  Future<SupportChatMessage> send(
    String clientId, {
    required String viewerId,
    required String text,
    required String requestId,
    String? replyToMessageId,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.post<Object?>(
      '${_path(clientId)}/messages',
      data: {
        'text': text,
        'request_id': requestId,
        'reply_to_message_id': ?replyToMessageId,
      },
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    return SupportChatMessage.fromJson(_data(response.data)['message']);
  }, action: 'send your message');

  Future<void> changeMessage(
    String clientId, {
    required String viewerId,
    required String messageId,
    required String action,
    String? text,
  }) => _request(clientId, viewerId, () async {
    await _dio.patch<Object?>(
      '${_path(clientId)}/messages/$messageId',
      data: {'action': action, 'text': ?text},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
  }, action: 'update this message');

  Future<void> changePreferences(
    String clientId, {
    required String viewerId,
    required String setting,
    required bool value,
  }) => _request(clientId, viewerId, () async {
    await _dio.patch<Object?>(
      '${_path(clientId)}/preferences',
      data: {setting: value},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
  }, action: 'update this conversation');

  Future<SupportChatMessage> sendAttachment(
    String clientId, {
    required String viewerId,
    required SupportChatAttachmentDraft draft,
    void Function(double)? onProgress,
  }) => _request(clientId, viewerId, () async {
    Future<Response<Object?>> upload() => _dio.post<Object?>(
      '${_path(clientId)}/attachments',
      data: draft.bytes,
      options: Options(
        contentType: draft.details.contentType,
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 35),
        extra: {ApiClient.expectedAccountUid: viewerId},
        headers: {
          'X-FitNep-Upload-Id': draft.requestId,
          'X-FitNep-File-Name': Uri.encodeComponent(draft.details.fileName),
        },
      ),
      onSendProgress: (sent, total) {
        if (total > 0) onProgress?.call((sent / total).clamp(0.0, 1.0));
      },
    );
    Response<Object?> response;
    try {
      response = await upload();
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final body = error.response?.data;
      final code = body is Map ? body['code'] : null;
      final timedOut =
          connectionFailureKind(error) == ConnectionFailureKind.timeout;
      final serviceFailure = status == 502 || status == 503 || status == 504;
      if ((!timedOut && !serviceFailure) ||
          code == 'attachment-storage-not-configured' ||
          code == 'support-chat-busy') {
        rethrow;
      }
      // This upload reuses the draft's ID and bytes even if the first response was lost.
      await Future<void>.delayed(readRetryDelays.first);
      response = await upload();
    }
    final message = SupportChatMessage.fromJson(
      _data(response.data)['message'],
    );
    if (message.senderId != viewerId ||
        message.attachment?.fileName != draft.details.fileName ||
        message.attachment?.contentType != draft.details.contentType) {
      throw const FormatException('Chat attachment does not match the upload.');
    }
    return message;
  }, action: 'send the attachment');

  Future<Map<String, StaffChatSummary>> staffInbox({
    required String viewerId,
    required List<String> clientIds,
  }) => _request(viewerId, viewerId, () async {
    final result = <String, StaffChatSummary>{};
    for (var i = 0; i < clientIds.length; i += 25) {
      final batch = clientIds.skip(i).take(25).toList(growable: false);
      final response = await _dio.post<Object?>(
        'support-chat/unread',
        data: {'client_ids': batch, 'include_summaries': true},
        options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
      );
      final data = _data(response.data);
      if (!data.containsKey('summaries')) {
        // An older backend can still provide an unread dot during rollout.
        final ids = data['unread_client_ids'];
        if (ids is! List ||
            ids.any((id) => id is! String || !batch.contains(id))) {
          throw const FormatException('Invalid Support Chat unread status.');
        }
        for (final id in ids.cast<String>()) {
          result[id] = const StaffChatSummary(unreadCount: null);
        }
        continue;
      }
      final summaries = data['summaries'];
      if (summaries is! List) {
        throw const FormatException('Invalid Support Chat inbox.');
      }
      for (final summary in summaries) {
        if (summary is! Map ||
            summary['client_id'] is! String ||
            !batch.contains(summary['client_id'])) {
          throw const FormatException('Invalid Support Chat inbox client.');
        }
        result[summary['client_id'] as String] = StaffChatSummary.fromJson(
          summary,
        );
      }
    }
    return result;
  }, action: 'load the chat inbox');

  Future<SupportChatReceipts> syncReceipts(
    String clientId, {
    required String viewerId,
    required List<String> read,
    required List<String> outgoing,
    bool checkForNewMessages = false,
    String? latestMessageId,
    int? visibilityRevision,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.post<Object?>(
      '${_path(clientId)}/receipts',
      data: {
        'read_ids': read,
        'outgoing_ids': outgoing,
        if (checkForNewMessages) 'after_message_id': latestMessageId,
        'visibility_revision': ?visibilityRevision,
      },
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final data = _data(response.data);
    Set<String> ids(String key, List<String> requested) {
      final values = data[key];
      if (values is! List ||
          values.any((id) => id is! String || !requested.contains(id))) {
        throw const FormatException('Invalid Support Chat receipts.');
      }
      return values.cast<String>().toSet();
    }

    return (
      seen: ids('seen_ids', outgoing),
      read: ids('read_ids', read),
      hasNewMessages: data['has_new_messages'] == true,
      historyChanged: data['history_changed'] == true,
    );
  }, action: 'update message status');

  Future<Uint8List> downloadAttachment(
    String clientId, {
    required String viewerId,
    required String messageId,
    required SupportChatAttachment attachment,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.get<Uint8List>(
      '${_path(clientId)}/attachments/${Uri.encodeComponent(messageId)}',
      options: Options(
        responseType: ResponseType.bytes,
        extra: {ApiClient.expectedAccountUid: viewerId},
      ),
    );
    final bytes = response.data;
    final type = response.headers
        .value(Headers.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (bytes == null ||
        bytes.length != attachment.sizeBytes ||
        bytes.length > maxSupportChatAttachmentBytes ||
        type != attachment.contentType) {
      throw const FormatException('Invalid chat attachment download.');
    }
    return bytes;
  }, action: 'open the attachment');

  Future<List<SupportChatEscalation>> escalatedRequests({
    required String viewerId,
  }) => _request('', viewerId, () async {
    final response = await _dio.get<Object?>(
      'support-chat-escalations',
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final items = _data(response.data)['escalations'] as List;
    return items
        .cast<Map<String, dynamic>>()
        .map(SupportChatEscalation.fromJson)
        .toList();
  }, action: 'load escalated requests');

  Future<SupportChatEscalation?> escalation(
    String clientId, {
    required String viewerId,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.get<Object?>(
      '${_path(clientId)}/escalation',
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final data = _data(response.data)['escalation'] as Map<String, dynamic>?;
    return data == null ? null : SupportChatEscalation.fromJson(data);
  }, action: 'load the escalation');

  Future<void> changeEscalation(
    String clientId, {
    required String viewerId,
    required bool resolve,
    required String text,
    List<String> messageIds = const [],
  }) => _request(clientId, viewerId, () async {
    final action = resolve ? 'resolve' : 'escalate';
    final field = resolve ? 'summary' : 'reason';
    await _dio.post<Object?>(
      '${_path(clientId)}/escalation/$action',
      data: {field: text, if (!resolve) 'message_ids': messageIds},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
  }, action: resolve ? 'resolve the escalation' : 'escalate the concern');

  Future<void> markEscalationInProgress(
    String clientId, {
    required String viewerId,
  }) => _request(clientId, viewerId, () async {
    await _dio.post<Object?>(
      '${_path(clientId)}/escalation/in-progress',
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
  }, action: 'mark escalation as in progress');

  Future<List<SupportChatEscalationAudit>> escalationAudit(
    String clientId, {
    required String viewerId,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.get<Object?>(
      '${_path(clientId)}/escalation/audit',
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final records = _data(response.data)['records'] as List;
    return records
        .cast<Map<String, dynamic>>()
        .map(
          (item) =>
              SupportChatEscalationAudit.fromMap(item['id'] as String, item),
        )
        .toList();
  }, action: 'load escalation history');

  String _path(String clientId) =>
      'support-chat/${Uri.encodeComponent(clientId)}';

  Map<String, dynamic> _data(Object? payload) {
    if (payload case {'data': final Map<String, dynamic> data}) return data;
    throw const FormatException('Missing Support Chat response data.');
  }

  Future<T> _request<T>(
    String clientId,
    String viewerId,
    Future<T> Function() request, {
    required String action,
  }) async {
    try {
      return await request();
    } on DioException catch (error) {
      throw _failure(error, action, ownChat: clientId == viewerId);
    } on FormatException {
      throw const SupportChatFailure(
        SupportChatFailureKind.other,
        'FitNep returned an unreadable chat response. Please try again.',
      );
    }
  }
}

SupportChatFailure supportChatLocked({required bool ownChat}) =>
    SupportChatFailure(
      SupportChatFailureKind.locked,
      ownChat
          ? SupportChatScreenText.lockedMessage
          : 'Support Chat opens after this client’s first diet plan is '
                'published.',
    );

/// [ownChat]: the reader is the client, so the messages speak to them.
SupportChatFailure _failure(
  DioException error,
  String action, {
  required bool ownChat,
}) {
  final response = error.response;
  final cause = error.error;
  if (response == null && cause is DioException) {
    return _failure(cause, action, ownChat: ownChat);
  }
  final status = response?.statusCode;
  if (status == 401 || cause is ApiAccountChanged) {
    return const SupportChatFailure(
      SupportChatFailureKind.sessionExpired,
      'Your session has ended. Please sign in again.',
    );
  }
  var payload = response?.data;
  if (payload is List<int>) {
    try {
      payload = jsonDecode(utf8.decode(payload));
    } on FormatException {
      payload = null;
    }
  }
  final code = payload is Map ? payload['code'] : null;
  final detail = payload is Map && payload['error'] is String
      ? payload['error'] as String
      : null;
  return switch (status) {
    403 when ownChat && code == 'support-chat-sharing-required' =>
      SupportChatFailure(
        SupportChatFailureKind.sharingOff,
        action == 'open the attachment'
            ? 'Turn on Support Chat in Privacy preferences to open attachments.'
            : SupportChatScreenText.sharingOff,
      ),
    403 => SupportChatFailure(
      SupportChatFailureKind.accessDenied,
      ownChat
          ? 'Your account does not have access to Support Chat.'
          : SupportChatScreenText.staffUnavailableMessage,
    ),
    409 when code == 'support-chat-locked' => supportChatLocked(
      ownChat: ownChat,
    ),
    409 when code == 'message-removed' => const SupportChatFailure(
      SupportChatFailureKind.messageRemoved,
      'This message was already deleted.',
    ),
    400 || 404 || 409 || 413 || 429 => SupportChatFailure(
      SupportChatFailureKind.other,
      detail ?? 'Could not $action. Please try again.',
    ),
    503 when code == 'support-chat-busy' => const SupportChatFailure(
      SupportChatFailureKind.other,
      'The chat is busy. Try again in a moment.',
    ),
    503 when code == 'attachment-storage-not-configured' =>
      const SupportChatFailure(
        SupportChatFailureKind.other,
        'Chat attachment storage is not set up on the FitNep server.',
      ),
    503 when code == 'attachment-storage-unavailable' =>
      const SupportChatFailure(
        SupportChatFailureKind.other,
        'Chat attachment storage is temporarily unavailable. Please try again.',
      ),
    _ => SupportChatFailure(
      SupportChatFailureKind.other,
      connectionFailureMessage(error, action: action),
      canQueueOffline: switch (connectionFailureKind(error)) {
        ConnectionFailureKind.offline || ConnectionFailureKind.timeout => true,
        _ => false,
      },
    ),
  };
}
