import 'dart:async';
import 'dart:convert';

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
  int historyStatus = 200;
  String? historyCode;
  int sendStatus = 201;
  String? sendCode;

  /// Escalation endpoint configuration.
  int escalateStatus = 200;
  String? escalateCode;
  final escalationRequests = <Map<String, dynamic>>[];

  /// When set, the next history answer waits for it.
  Completer<void>? holdNextHistory;
  final requests = <RequestOptions>[];
  final sent = <Map<String, dynamic>>[];

  SupportChatRepository get repository => SupportChatRepository(
    Dio(BaseOptions(baseUrl: 'https://api.example.test/'))
      ..interceptors.add(this),
  );

  int get historyReads => requests
      .where((request) => request.method == 'GET')
      .where((request) => request.path.endsWith('/messages'))
      .length;

  /// The escalation requests received by the server, in order.
  List<Map<String, dynamic>> get escalations => escalationRequests;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    requests.add(options);
    Map<String, dynamic> data = const {};
    var status = 200;
    String? code;
    if (options.method == 'POST') {
      final body = Map<String, dynamic>.from(options.data as Map);
      if (options.path.endsWith('/escalate')) {
        escalationRequests.add(body);
        status = escalateStatus;
        code = escalateCode;
        if (status < 300) {
          data = {
            'escalation': {
              'conversation_id': 'conv-1',
              'client_id': 'asha',
              'staff_id': 'staff-1',
              'dietitian_id': 'dietitian-1',
              'reason': body['reason'],
              'escalated_at': '2026-12-15T04:00:00.000Z',
              'status': 'pending',
            },
          };
        } else {
          data = {'code': code, 'error': 'No'};
        }
      } else {
        sent.add(body);
        status = sendStatus;
        code = sendCode;
        final message = chatText(
          'sent-${body['request_id']}',
          body['text'] as String,
          sender: senderId,
          role: senderRole,
          name: senderName,
        );
        if (status < 300) {
          final (shown, next) = pages[null]!;
          if (shown.every((stored) => stored['id'] != message['id'])) {
            pages[null] = ([...shown, message], next);
          }
        }
        data = {'message': message};
      }
    } else if (options.path.endsWith('/messages')) {
      // Read when the request arrives, as a slow server answer would be.
      final page = pages[options.queryParameters['before']]!;
      status = locked ? 409 : historyStatus;
      code = locked ? 'support-chat-locked' : historyCode;
      data = {'messages': page.$1, 'next_before': page.$2};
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
