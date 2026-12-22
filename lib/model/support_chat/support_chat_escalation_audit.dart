/// One audit record of an escalation or resolution event on a support
/// conversation.
///
/// Audit records are append-only: once written they are never modified or
/// deleted, preserving a complete history of who escalated a concern, who
/// resolved it, and when.
import 'package:cloud_firestore/cloud_firestore.dart';

import 'support_chat_escalation_status.dart';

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
      escalatedAt: (data['escalated_at'] as Timestamp).toDate(),
      status: supportChatEscalationStatusFromString(
        data['escalation_status'] as String?,
      ),
      resolvedByUid: data['resolved_by_uid'] as String?,
      resolvedAt: data['resolved_at'] != null
          ? (data['resolved_at'] as Timestamp).toDate()
          : null,
      resolutionSummary: data['resolution_summary'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'conversation_id': conversationId,
      'client_id': clientId,
      'escalating_staff_uid': escalatingStaffUid,
      'dietitian_uid': dietitianUid,
      'reason': reason,
      'escalated_at': escalatedAt,
      'escalation_status': switch (status) {
        SupportChatEscalationStatus.escalated => 'escalated',
        SupportChatEscalationStatus.inProgress => 'in_progress',
        SupportChatEscalationStatus.resolved => 'resolved',
        SupportChatEscalationStatus.notEscalated => 'not_escalated',
      },
      if (resolvedByUid != null) 'resolved_by_uid': resolvedByUid,
      if (resolvedAt != null) 'resolved_at': resolvedAt,
      if (resolutionSummary != null) 'resolution_summary': resolutionSummary,
    };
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
