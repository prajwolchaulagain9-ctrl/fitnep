import 'package:cloud_firestore/cloud_firestore.dart';

/// A support conversation between a client and FitNep support staff.
/// One conversation exists per client; staff join when they first reply.
class SupportConversation {
  const SupportConversation({
    required this.id,
    required this.clientId,
    this.staffId,
    required this.createdAt,
    required this.updatedAt,
    this.lastMessage,
    this.lastMessageAt,
    this.clientReadAt,
    this.staffReadAt,
  });

  factory SupportConversation.fromMap(String id, Map<String, dynamic> data) {
    return SupportConversation(
      id: id,
      clientId: data['client_id'] as String,
      staffId: data['staff_id'] as String?,
      createdAt: (data['created_at'] as Timestamp).toDate(),
      updatedAt: (data['updated_at'] as Timestamp).toDate(),
      lastMessage: data['last_message'] as String?,
      lastMessageAt: data['last_message_at'] != null
          ? (data['last_message_at'] as Timestamp).toDate()
          : null,
      clientReadAt: data['client_read_at'] != null
          ? (data['client_read_at'] as Timestamp).toDate()
          : null,
      staffReadAt: data['staff_read_at'] != null
          ? (data['staff_read_at'] as Timestamp).toDate()
          : null,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'client_id': clientId,
      if (staffId != null) 'staff_id': staffId,
      'created_at': createdAt,
      'updated_at': updatedAt,
      if (lastMessage != null) 'last_message': lastMessage,
      if (lastMessageAt != null) 'last_message_at': lastMessageAt,
      if (clientReadAt != null) 'client_read_at': clientReadAt,
      if (staffReadAt != null) 'staff_read_at': staffReadAt,
    };
  }

  final String id;
  final String clientId;
  final String? staffId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? lastMessage;
  final DateTime? lastMessageAt;
  final DateTime? clientReadAt;
  final DateTime? staffReadAt;

  /// True when the client has unread messages (staff sent something the client hasn't read).
  bool get clientHasUnread {
    if (staffId == null) return false;
    if (lastMessageAt == null || clientReadAt == null) return lastMessageAt != null;
    return lastMessageAt!.isAfter(clientReadAt!);
  }

  /// True when staff has unread messages (client sent something staff hasn't read).
  bool get staffHasUnread {
    if (lastMessageAt == null || staffReadAt == null) return lastMessageAt != null;
    return lastMessageAt!.isAfter(staffReadAt!);
  }

  /// Unread count for the given participant (0 or 1 for a single conversation thread).
  int unreadCountFor(String participantUid) {
    if (participantUid == clientId) return clientHasUnread ? 1 : 0;
    if (participantUid == staffId) return staffHasUnread ? 1 : 0;
    return 0;
  }
}
