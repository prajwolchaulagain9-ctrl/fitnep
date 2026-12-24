import 'dart:convert';

import 'package:crypto/crypto.dart';

/// One support chat message queued on this device while it could not reach
/// the Support Chat API.
///
/// The [id] and [createdAt] are assigned once, before the first transmission
/// attempt, and are reused on every retry. The server therefore stores the
/// message at most once, even if the same attempt is retried after
/// reconnecting.
class QueuedSupportMessage {
  const QueuedSupportMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.senderRole,
    required this.senderName,
    required this.createdAt,
    required this.text,
    required this.state,
    this.error,
    this.replyToMessageId,
  });

  factory QueuedSupportMessage.fromJson(Map<String, dynamic> json) {
    final createdAt = (json['created_at'] is String)
        ? DateTime.tryParse(json['created_at'] as String)
        : null;
    return QueuedSupportMessage(
      id: json['id'] as String,
      conversationId: json['conversation_id'] as String,
      senderId: json['sender_id'] as String,
      senderRole: json['sender_role'] as String,
      senderName: json['sender_name'] as String? ?? '',
      createdAt: createdAt ?? DateTime.now(),
      text: json['text'] as String? ?? '',
      state: switch (json['state'] as String?) {
        'sent' => SupportMessageDeliveryState.sent,
        'failed' => SupportMessageDeliveryState.failed,
        _ => SupportMessageDeliveryState.sending,
      },
      error: json['error'] as String?,
      replyToMessageId: json['reply_to_message_id'] as String?,
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'conversation_id': conversationId,
    'sender_id': senderId,
    'sender_role': senderRole,
    'sender_name': senderName,
    'created_at': createdAt.toIso8601String(),
    'text': text,
    'state': switch (state) {
      SupportMessageDeliveryState.sending => 'sending',
      SupportMessageDeliveryState.sent => 'sent',
      SupportMessageDeliveryState.failed => 'failed',
    },
    'error': ?error,
    'reply_to_message_id': ?replyToMessageId,
  };

  QueuedSupportMessage copyWith({
    SupportMessageDeliveryState? state,
    String? error,
  }) {
    return QueuedSupportMessage(
      id: id,
      conversationId: conversationId,
      senderId: senderId,
      senderRole: senderRole,
      senderName: senderName,
      createdAt: createdAt,
      text: text,
      state: state ?? this.state,
      error: error,
      replyToMessageId: replyToMessageId,
    );
  }

  /// The client-assigned message ID, reused on every retry.
  final String id;

  /// Same ID as the API, so a restored draft is hidden if its send succeeded.
  String get serverMessageId => sha256
      .convert(
        utf8.encode(
          jsonEncode([senderId, senderId, 'support_chat_message', id]),
        ),
      )
      .toString();

  /// The conversation this message belongs to.
  final String conversationId;

  final String senderId;
  final String senderRole;
  final String senderName;

  /// The original timestamp, preserved across retries and restarts.
  final DateTime createdAt;

  final String text;

  /// Current delivery state of the queued message.
  final SupportMessageDeliveryState state;

  /// The most recent failure message, when [state] is [failed].
  final String? error;

  final String? replyToMessageId;
}

/// Delivery state of a locally queued support message.
enum SupportMessageDeliveryState {
  /// Being transmitted to the server (first attempt or retry).
  sending,

  /// The server confirmed the message.
  sent,

  /// The last transmission failed; the message stays queued and can be
  /// retried without creating a new message.
  failed,
}
