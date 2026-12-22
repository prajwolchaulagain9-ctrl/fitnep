/// The escalation status of a support conversation.
///
/// Status progression: notEscalated → escalated → inProgress → resolved.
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

  /// The concern has been resolved; the conversation remains open but no
  /// further action is expected.
  resolved,
}

/// Parses a status string from the server, returning [notEscalated] for
/// unknown values.
SupportChatEscalationStatus supportChatEscalationStatusFromString(
  String? value,
) =>
    switch (value) {
      'escalated' => SupportChatEscalationStatus.escalated,
      'in_progress' => SupportChatEscalationStatus.inProgress,
      'resolved' => SupportChatEscalationStatus.resolved,
      _ => SupportChatEscalationStatus.notEscalated,
    };
