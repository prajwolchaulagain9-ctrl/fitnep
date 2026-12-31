import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/account.dart';
import '../models/support_chat_quick_reply.dart';
import '../../shared/data/api_client.dart';
import '../../shared/data/api_client_provider.dart';
import '../../shared/data/friendly_error.dart';

final supportChatQuickReplyRepositoryProvider =
    Provider<SupportChatQuickReplyRepository>(
      (ref) =>
          SupportChatQuickReplyRepository(ref.watch(apiClientProvider).dio),
    );

class SupportChatQuickReplyRepository {
  const SupportChatQuickReplyRepository(this._dio);

  static const _path = 'support-chat-quick-replies';
  final Dio _dio;

  Future<List<SupportChatQuickReply>> list(String viewerId) =>
      _request(viewerId, 'GET', _path, 'load your quick replies', (data) {
        if (data['quick_replies'] case final List<Object?> replies) {
          return List.unmodifiable(replies.map(SupportChatQuickReply.fromJson));
        }
        throw const FormatException('Missing quick replies.');
      });

  Future<void> save(
    String viewerId, {
    required String title,
    required String text,
    required String requestId,
    SupportChatQuickReply? reply,
  }) => _request(
    viewerId,
    reply == null ? 'POST' : 'PATCH',
    reply == null ? _path : '$_path/${reply.id}',
    'save this quick reply',
    (data) => SupportChatQuickReply.fromJson(data['quick_reply']),
    body: {
      'title': title,
      'text': text,
      if (reply == null)
        'request_id': requestId
      else
        'revision': reply.revision,
    },
  );

  Future<void> delete(String viewerId, SupportChatQuickReply reply) => _request(
    viewerId,
    'POST',
    '$_path/${reply.id}/delete',
    'delete this quick reply',
    (data) {
      if (data['deleted'] != true) {
        throw const FormatException('Delete was not confirmed.');
      }
    },
    body: {'revision': reply.revision},
  );

  Future<T> _request<T>(
    String viewerId,
    String method,
    String path,
    String action,
    T Function(Map data) decode, {
    Map<String, Object>? body,
  }) async {
    try {
      final response = await _dio.request<Object?>(
        path,
        data: body,
        options: Options(
          method: method,
          extra: {ApiClient.expectedAccountUid: viewerId},
        ),
      );
      if (response.data case {'data': final Map data}) return decode(data);
      throw const FormatException('Missing response data.');
    } on DioException catch (error) {
      final failure = error.error is DioException
          ? error.error as DioException
          : error;
      if (failure.error is ApiAccountChanged) {
        throw const AuthorizationFailure(
          'Your session has changed. Open Quick replies again.',
        );
      }
      final status = failure.response?.statusCode;
      final payload = failure.response?.data;
      final code = payload is Map ? payload['code'] : null;
      if (method != 'GET' &&
          (status == 404 && code == 'not-found' ||
              status == 409 && code == 'stale-revision')) {
        throw const QuickReplyChanged();
      }
      if (status == 400 || status == 409) {
        if (payload case {'error': final String message}) {
          throw AuthorizationFailure(message);
        }
      }
      throw AuthorizationFailure(friendlyErrorMessage(failure, action: action));
    } on FormatException {
      throw AuthorizationFailure('FitNep could not $action. Please try again.');
    }
  }
}

class QuickReplyChanged extends AuthorizationFailure {
  const QuickReplyChanged()
    : super(
        'This quick reply changed. Close the editor to see the latest version.',
      );
}
