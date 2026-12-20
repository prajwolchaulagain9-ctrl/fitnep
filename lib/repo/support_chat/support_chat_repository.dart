import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/shared/support_chat_text.dart';
import '../../model/support_chat/support_chat_message.dart';
import '../shared/api_client.dart';
import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';

final supportChatRepositoryProvider = Provider<SupportChatRepository>(
  (ref) => SupportChatRepository(ref.watch(apiClientProvider).dio),
);

/// The Support Chat API, for the client and their assigned staff. The server
/// checks the reader, the care team, the client's consent and the unlock on
/// every request, and records each read, so a chat is loaded only when someone
/// opens it.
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
    return switch (_data(response.data)['support_chat']) {
      {'status': 'locked'} => (unlocked: false, canSend: false),
      {'status': 'unlocked', 'can_send': final bool canSend} => (
        unlocked: true,
        canSend: canSend,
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
      queryParameters: {'limit': '50', 'before': ?before},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final data = _data(response.data);
    final messages = data['messages'];
    final next = data['next_before'];
    if (messages is! List ||
        (next != null && (next is! String || next == before))) {
      throw const FormatException('Invalid Support Chat page.');
    }
    return (
      messages: List<SupportChatMessage>.unmodifiable(
        messages.map(SupportChatMessage.fromJson),
      ),
      nextBefore: next as String?,
    );
  }, action: 'load this chat');

  /// Pass the same [requestId] again to safely retry the same text.
  Future<SupportChatMessage> send(
    String clientId, {
    required String viewerId,
    required String text,
    required String requestId,
  }) => _request(clientId, viewerId, () async {
    final response = await _dio.post<Object?>(
      '${_path(clientId)}/messages',
      data: {'text': text, 'request_id': requestId},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    return SupportChatMessage.fromJson(_data(response.data)['message']);
  }, action: 'send your message');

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
  final payload = response?.data;
  final code = payload is Map ? payload['code'] : null;
  final detail = payload is Map && payload['error'] is String
      ? payload['error'] as String
      : null;
  return switch (status) {
    403 when ownChat && code == 'support-chat-sharing-required' =>
      const SupportChatFailure(
        SupportChatFailureKind.sharingOff,
        SupportChatScreenText.sharingOff,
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
    400 || 409 || 429 => SupportChatFailure(
      SupportChatFailureKind.other,
      detail ?? 'Check your message and try again.',
    ),
    503 when code == 'support-chat-busy' => const SupportChatFailure(
      SupportChatFailureKind.other,
      'The chat is busy. Try again in a moment.',
    ),
    _ => SupportChatFailure(
      SupportChatFailureKind.other,
      connectionFailureMessage(error, action: action),
    ),
  };
}
