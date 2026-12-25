import 'support_chat_escalation_status.dart';

class SupportChatEscalation {
  const SupportChatEscalation({
    required this.clientId,
    required this.clientName,
    required this.escalatedAt,
    required this.status,
    this.reason,
    this.sharedMessageCount,
    this.hasUnreadReply = false,
  });

  factory SupportChatEscalation.fromJson(Map<String, dynamic> json) =>
      SupportChatEscalation(
        clientId: json['client_id'] as String,
        clientName: json['client_name'] as String,
        escalatedAt: DateTime.parse(json['escalated_at'] as String),
        status: supportChatEscalationStatusFromString(json['status'] as String),
        reason: json['reason'] as String?,
        sharedMessageCount: json['shared_message_count'] as int?,
        hasUnreadReply: json['has_unread_reply'] == true,
      );

  final String clientId;
  final String clientName;
  final DateTime escalatedAt;
  final SupportChatEscalationStatus status;
  final String? reason;

  /// How many client messages staff selected; null for older escalations.
  final int? sharedMessageCount;

  /// The client's latest direct reply has not been on this dietitian's screen.
  final bool hasUnreadReply;

  /// Shared, and not opened by the dietitian yet.
  bool get isNew => status == SupportChatEscalationStatus.escalated;
}
