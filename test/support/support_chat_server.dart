import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';

/// A text message as the API returns it. Fictional people only.
Map<String, dynamic> chatText(
  String id,
  String text, {
  String sender = 'asha',
  String role = 'client',
  String name = 'Asha Sharma',
}) => {
  'id': id,
  'type': 'text',
  'sender_id': sender,
  'sender_role': role,
  'sender_name': name,
  'text': text,
  'created_at': '2026-12-15T04:00:00.000Z',
};

Map<String, dynamic> chatPhoto(String recordId) => {
  'id': 'message-of-$recordId',
  'type': 'meal_photo',
  'sender_id': 'asha',
  'sender_role': 'client',
  'sender_name': 'Asha Sharma',
  'created_at': '2026-12-15T05:00:00.000Z',
  'photo': {
    'record_id': recordId,
    'content_type': 'image/jpeg',
    'meal': null,
    'recorded_at': '2026-12-15T05:00:00.000Z',
  },
};

/// Answers the Support Chat API from memory and records every request.
class FakeSupportChatServer extends Interceptor {
  FakeSupportChatServer({
    this.senderId = 'staff-1',
    this.senderRole = 'staff',
    this.senderName = 'Hari',
  });

  /// The account whose messages the POST route stores.
  final String senderId;
  final String senderRole;
  final String senderName;

  /// Pages by their `before` cursor; null is the newest page.
  Map<String?, (List<Map<String, dynamic>>, String?)> pages = {
    null: (const [], null),
  };
  bool locked = false;
  bool canSend = true;
  Map<String, dynamic>? escalation;

  /// The open concern's events, which the real server gives its dietitian only.
  List<Map<String, dynamic>> escalationEvents = const [];

  /// The client shares under the wording before version 2.
  bool consentUpdateRequired = false;

  /// Bodies sent to escalate or resolve, and the refusal to answer with.
  final escalationChanges = <(String, Map<String, dynamic>)>[];
  ({int status, String code, String error})? escalationRefusal;
  int historyStatus = 200;
  String? historyCode;
  int sendStatus = 201;
  String? sendCode;
  Completer<void>? holdNextSend;
  bool loseNextSendResponse = false;
  final unreadClients = <String>{};
  List<Map<String, dynamic>>? inboxSummaries;
  int inboxStatus = 200;
  Completer<void>? holdNextInbox;
  int attachmentStatus = 201;
  String? attachmentCode;
  bool saveAttachmentBeforeError = false;
  Completer<void>? holdNextAttachment;
  int downloadStatus = 200;
  String? downloadCode;
  final attachments = <String, ({Uint8List bytes, String contentType})>{};

  /// When set, the next history answer waits for it.
  Completer<void>? holdNextHistory;
  final requests = <RequestOptions>[];
  final sent = <Map<String, dynamic>>[];
  final seenByRecipient = <String>{};
  int visibilityRevision = 0;

  SupportChatRepository get repository => SupportChatRepository(
    Dio(BaseOptions(baseUrl: 'https://api.example.test/'))
      ..interceptors.add(this),
  );

  int get historyReads => requests
      .where((request) => request.method == 'GET')
      .where((request) => request.path.endsWith('/messages'))
      .length;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    requests.add(options);
    if (options.method == 'GET' && options.path.contains('/attachments/')) {
      final file = attachments[options.path.split('/').last];
      final status = downloadStatus != 200
          ? downloadStatus
          : file == null
          ? 404
          : 200;
      final response = Response<Object?>(
        requestOptions: options,
        statusCode: status,
        headers: Headers.fromMap({
          Headers.contentTypeHeader: [
            status == 200 ? file!.contentType : 'application/json',
          ],
        }),
        data: status == 200
            ? file!.bytes
            : Uint8List.fromList(
                utf8.encode(jsonEncode({'code': downloadCode})),
              ),
      );
      if (status == 200) {
        handler.resolve(response);
      } else {
        handler.reject(
          DioException.badResponse(
            statusCode: status,
            requestOptions: options,
            response: response,
          ),
        );
      }
      return;
    }
    Map<String, dynamic> data = const {};
    var status = 200;
    String? code;
    if (options.path == 'support-chat/unread') {
      final hold = holdNextInbox;
      holdNextInbox = null;
      if (hold != null) await hold.future;
      status = inboxStatus;
      final ids = (options.data as Map)['client_ids'] as List<String>;
      data = {
        'unread_client_ids': ids.where(unreadClients.contains).toList(),
        if (inboxSummaries case final summaries?)
          'summaries': summaries
              .where((summary) => ids.contains(summary['client_id']))
              .toList(),
      };
    } else if (options.path == 'support-chat-escalations') {
      data = {
        'escalations': [?escalation],
      };
      status = historyStatus == 403 ? 200 : historyStatus;
      code = historyCode;
    } else if (options.path.endsWith('/escalation/audit')) {
      status = senderRole == 'dietitian' ? historyStatus : 403;
      code = historyCode;
      data = {'records': escalationEvents};
    } else if (options.method == 'GET' &&
        options.path.endsWith('/escalation')) {
      data = {'escalation': escalation};
    } else if (options.method == 'POST' &&
        options.path.contains('/escalation/')) {
      final action = options.path.split('/').last;
      escalationChanges.add((
        action,
        Map<String, dynamic>.from(options.data as Map),
      ));
      if (escalationRefusal case final refusal?) {
        handler.reject(
          DioException.badResponse(
            statusCode: refusal.status,
            requestOptions: options,
            response: Response<Object?>(
              requestOptions: options,
              statusCode: refusal.status,
              data: {'code': refusal.code, 'error': refusal.error},
            ),
          ),
        );
        return;
      }
      // Resolving ends the dietitian's access, as on the real server.
      if (action == 'resolve') {
        escalation = null;
        historyStatus = 403;
        historyCode = 'permission-denied';
      }
      data = {'updated': true};
    } else if (options.method == 'PATCH' &&
        options.path.contains('/messages/')) {
      final id = options.path.split('/').last;
      final body = options.data as Map<String, Object?>;
      final original = pages[null]!.$1;
      pages[null] = (
        [
          for (final message in original)
            if (message['id'] != id)
              message
            else if (body['action'] == 'edit')
              {
                ...message,
                'text': body['text'],
                'edited_at': DateTime.now().toUtc().toIso8601String(),
              },
        ],
        null,
      );
      visibilityRevision++;
      data = {'updated': true};
    } else if (options.method == 'POST' && options.path.endsWith('/receipts')) {
      final body = options.data as Map<String, Object?>;
      final outgoing = body['outgoing_ids'] as List<String>;
      data = {
        'seen_ids': outgoing.where(seenByRecipient.contains).toList(),
        'read_ids': body['read_ids'],
        if (body.containsKey('after_message_id'))
          'has_new_messages':
              pages[null]?.$1.lastOrNull?['id'] != body['after_message_id'],
        if (body.containsKey('visibility_revision'))
          'history_changed': body['visibility_revision'] != visibilityRevision,
      };
    } else if (options.method == 'POST' &&
        options.path.endsWith('/attachments')) {
      final bytes = options.data as Uint8List;
      final id = 'file-${options.headers['X-FitNep-Upload-Id']}';
      final name = Uri.decodeComponent(
        options.headers['X-FitNep-File-Name'] as String,
      );
      final type = options.contentType!;
      // Snapshot the outcome before dropping or completing the reply.
      status = attachmentStatus;
      code = attachmentCode;
      final message = {
        ...chatText(
          id,
          '',
          sender: senderId,
          role: senderRole,
          name: senderName,
        ),
        'type': 'attachment',
        'attachment': {
          'file_name': name,
          'content_type': type,
          'size_bytes': bytes.length,
        },
      }..remove('text');
      if (status < 300 || saveAttachmentBeforeError) {
        final (shown, next) = pages[null]!;
        if (!attachments.containsKey(id)) {
          attachments[id] = (bytes: bytes, contentType: type);
          pages[null] = ([...shown, message], next);
        }
      }
      options.onSendProgress?.call(bytes.length ~/ 2, bytes.length);
      final hold = holdNextAttachment;
      holdNextAttachment = null;
      await hold?.future;
      data = {'message': message};
    } else if (options.method == 'POST') {
      final body = Map<String, dynamic>.from(options.data as Map);
      sent.add(body);
      final hold = holdNextSend;
      holdNextSend = null;
      if (hold != null) await hold.future;
      status = sendStatus;
      code = sendCode;
      final message = chatText(
        'sent-${body['request_id']}',
        body['text'] as String,
        sender: senderId,
        role: senderRole,
        name: senderName,
      );
      if (body['reply_to_message_id'] case final String id) {
        final original = pages.values
            .expand((page) => page.$1)
            .firstWhere((item) => item['id'] == id);
        message['reply_to'] = {
          'message_id': id,
          'sender_id': original['sender_id'],
          'sender_name': original['sender_name'],
          'excerpt': original['text'],
        };
      }
      if (status < 300) {
        final (shown, next) = pages[null]!;
        if (shown.every((stored) => stored['id'] != message['id'])) {
          pages[null] = ([...shown, message], next);
        }
      }
      if (loseNextSendResponse) {
        loseNextSendResponse = false;
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        );
        return;
      }
      data = {'message': message};
    } else if (options.path.endsWith('/messages')) {
      // Read when the request arrives, as a slow server answer would be.
      final page = pages[options.queryParameters['before']]!;
      status = locked ? 409 : historyStatus;
      code = locked ? 'support-chat-locked' : historyCode;
      data = {
        'messages': page.$1,
        'next_before': page.$2,
        'visibility_revision': visibilityRevision,
      };
      final hold = holdNextHistory;
      holdNextHistory = null;
      await hold?.future;
    } else {
      status = historyStatus;
      code = historyCode;
      data = {
        'support_chat': locked
            ? {'status': 'locked'}
            : {
                'status': 'unlocked',
                'can_send': canSend,
                'conversation': <String, dynamic>{},
                if (consentUpdateRequired) 'consent_update_required': true,
              },
      };
    }
    final response = Response<Object?>(
      requestOptions: options,
      statusCode: status,
      data: jsonDecode(
        jsonEncode(
          status < 300 ? {'data': data} : {'code': code, 'error': 'No'},
        ),
      ),
    );
    if (status < 300) {
      handler.resolve(response);
    } else {
      handler.reject(
        DioException.badResponse(
          statusCode: status,
          requestOptions: options,
          response: response,
        ),
      );
    }
  }
}
