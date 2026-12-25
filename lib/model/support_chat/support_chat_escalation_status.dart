/// The escalation status of a support conversation.
///
/// Status progression: notEscalated → escalated → inProgress → resolved, or
/// closed when the client withdraws consent or the dietitian changes.
/// Statuses are updated only through authorized backend operations — the
/// Flutter application never changes a status directly.
enum SupportChatEscalationStatus {
  /// The conversation has not been escalated to a dietitian.
  notEscalated,

  /// The conversation has been escalated and is waiting for the dietitian
  /// to open it.
  escalated,

  /// The dietitian has opened the conversation and is actively engaged.
  inProgress,

  /// The dietitian resolved the concern; their access to it has ended.
  resolved,

  /// The concern ended without a resolution. It never reopens.
  closed;

  /// Only an open escalation gives the dietitian any access.
  bool get isOpen => this == escalated || this == inProgress;
}

/// Parses a status string from the server, returning [notEscalated] for
/// unknown values.
SupportChatEscalationStatus supportChatEscalationStatusFromString(
  String? value,
) => switch (value) {
  'escalated' => SupportChatEscalationStatus.escalated,
  'in_progress' => SupportChatEscalationStatus.inProgress,
  'resolved' => SupportChatEscalationStatus.resolved,
  'closed' => SupportChatEscalationStatus.closed,
  _ => SupportChatEscalationStatus.notEscalated,
};
