/// One escalation record returned by the server when staff escalates a
/// client's Support Chat conversation to their assigned dietitian.
///
/// The server creates the escalation record and sends a Firebase Cloud
/// Messaging notification to the verified assigned dietitian. The Flutter
/// application never supplies the dietitian ID — it is determined server-side
/// from the client's current assignment.
class SupportChatEscalation {
  const SupportChatEscalation({
    required this.conversationId,
    required this.clientId,
    required this.staffId,
    required this.dietitianId,
    required this.reason,
    required this.escalatedAt,
    required this.status,
  });

  factory SupportChatEscalation.fromJson(Map<String, dynamic> json) {
    if (json case {
      'conversation_id': final String conversationId,
      'client_id': final String clientId,
      'staff_id': final String staffId,
      'dietitian_id': final String dietitianId,
      'reason': final String reason,
      'escalated_at': final String escalatedAt,
      'status': final String status,
    }) {
      return SupportChatEscalation(
        conversationId: conversationId,
        clientId: clientId,
        staffId: staffId,
        dietitianId: dietitianId,
        reason: reason,
        escalatedAt: DateTime.tryParse(escalatedAt) ?? DateTime.now(),
        status: status,
      );
    }
    throw const FormatException('Invalid support chat escalation record.');
  }

  /// The existing conversation ID — no new conversation is created.
  final String conversationId;

  /// The client whose concern is being escalated.
  final String clientId;

  /// The staff member who initiated the escalation.
  final String staffId;

  /// The dietitian currently assigned to the client (server-determined).
  final String dietitianId;

  /// The escalation reason entered by staff.
  final String reason;

  /// When the escalation was created (server timestamp).
  final DateTime escalatedAt;

  /// Current escalation status, e.g. 'pending', 'delivered', 'failed'.
  final String status;
}
