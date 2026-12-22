import 'package:cloud_firestore/cloud_firestore.dart';

/// One message in a Firestore-based support conversation.
/// Read receipts are tracked per participant in [readBy].
class SupportMessage {
  const SupportMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.senderRole,
    required this.senderName,
    required this.createdAt,
    required this.text,
    this.readBy = const {},
  });

  factory SupportMessage.fromMap(String id, Map<String, dynamic> data) {
    return SupportMessage(
      id: id,
      conversationId: data['conversation_id'] as String,
      senderId: data['sender_id'] as String,
      senderRole: data['sender_role'] as String,
      senderName: data['sender_name'] as String? ?? '',
      createdAt: (data['created_at'] as Timestamp).toDate(),
      text: data['text'] as String? ?? '',
      readBy: (data['read_by'] as Map?)?.cast<String, dynamic>() ?? {},
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'conversation_id': conversationId,
      'sender_id': senderId,
      'sender_role': senderRole,
      'sender_name': senderName,
      'created_at': createdAt,
      'text': text,
      'read_by': readBy,
    };
  }

  final String id;
  final String conversationId;
  final String senderId;
  final String senderRole;
  final String senderName;
  final DateTime createdAt;
  final String text;

  /// Map of participant UID to the timestamp they read this message.
  final Map<String, dynamic> readBy;

  /// True when [participantUid] has read this message.
  bool isReadBy(String participantUid) {
    return readBy.containsKey(participantUid);
  }
}
