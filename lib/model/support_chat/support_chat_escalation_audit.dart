import 'support_chat_escalation_status.dart';

/// One immutable escalation or resolution event.
class SupportChatEscalationAudit {
  const SupportChatEscalationAudit({
    required this.id,
    required this.conversationId,
    required this.clientId,
    required this.escalatingStaffUid,
    required this.dietitianUid,
    required this.reason,
    required this.escalatedAt,
    required this.status,
    this.resolvedByUid,
    this.resolvedAt,
    this.resolutionSummary,
  });

  factory SupportChatEscalationAudit.fromMap(
    String id,
    Map<String, dynamic> data,
  ) {
    return SupportChatEscalationAudit(
      id: id,
      conversationId: data['conversation_id'] as String,
      clientId: data['client_id'] as String,
      escalatingStaffUid: data['escalating_staff_uid'] as String,
      dietitianUid: data['dietitian_uid'] as String,
      reason: data['reason'] as String,
      escalatedAt: DateTime.parse(data['escalated_at'] as String),
      status: supportChatEscalationStatusFromString(
        data['escalation_status'] as String?,
      ),
      resolvedByUid: data['resolved_by_uid'] as String?,
      resolvedAt: data['resolved_at'] != null
          ? DateTime.parse(data['resolved_at'] as String)
          : null,
      resolutionSummary: data['resolution_summary'] as String?,
    );
  }

  /// The Firestore document ID of this audit record.
  final String id;

  /// The conversation this escalation belongs to.
  final String conversationId;

  /// The client whose concern was escalated.
  final String clientId;

  /// The staff member who initiated the escalation.
  final String escalatingStaffUid;

  /// The dietitian the conversation was escalated to.
  final String dietitianUid;

  /// The escalation reason provided by staff.
  final String reason;

  /// When the escalation was created.
  final DateTime escalatedAt;

  /// The escalation status at the time this record was written.
  final SupportChatEscalationStatus status;

  /// The dietitian who resolved the escalation, or null if unresolved.
  final String? resolvedByUid;

  /// When the escalation was resolved, or null if unresolved.
  final DateTime? resolvedAt;

  /// Optional summary of the resolution, provided by the resolving dietitian.
  final String? resolutionSummary;

  /// True when this audit record represents a resolved escalation.
  bool get isResolved => status == SupportChatEscalationStatus.resolved;
}
