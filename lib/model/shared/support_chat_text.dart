/// Owner-approved wording inside the chat (Phase C, 2026-12-13): the locked
/// chat (B1), sharing turned off (C1), chat unavailable to staff (C3) and the
/// emergency notice (D1, D2). Change only with the owner's approval.
abstract final class SupportChatScreenText {
  /// B1: the client's chat before their first diet plan is published.
  static const lockedTitle = 'Support Chat opens soon';
  static const lockedMessage =
      'Your chat with FitNep support staff opens once your first diet plan is '
      'published. Until then, you can follow your progress on the Home page.';

  /// C1: replaces the message box while Share Support Chat is off.
  static const sharingOff =
      'Support Chat sharing is off, so you can’t send messages and your '
      'support staff can’t see this chat. Turn it on in Privacy preferences to '
      'continue.';
  static const openPrivacyPreferences = 'Open privacy preferences';

  /// C3: staff who may not see this client's chat.
  static const staffUnavailableTitle = 'Chat not available';
  static const staffUnavailableMessage =
      'You can’t view this client’s Support Chat. They may have turned off '
      'chat sharing, or you may no longer be on their care team.';

  /// D1: always shown above the client's message box; opens D2 when tapped.
  static const emergencyNotice =
      'Not for emergencies. If you need urgent medical help, call your local '
      'emergency number or go to the nearest hospital.';

  /// D2: shown only when the client taps D1, never by itself.
  static const emergencyTitle = 'Support Chat is not an emergency service';
  static const emergencyMessage =
      'Messages are not monitored around the clock and may not be answered '
      'right away. Support Chat is not a substitute for medical care. If you '
      'have chest pain, difficulty breathing, severe bleeding, fainting, a '
      'severe allergic reaction or any other urgent symptoms, call your local '
      'emergency number or go to the nearest hospital immediately.';
  static const emergencyConfirm = 'I understand';

  /// E1: shown on the staff escalation button in the appbar.
  static const escalateButton = 'Escalate to Dietitian';

  /// E2: title of the escalation confirmation dialog.
  static const escalateTitle = 'Escalate to Dietitian';

  /// E3: body of the escalation confirmation dialog, personalized with the
  /// client's name. Never exposes private client information.
  static String escalateMessage(String clientName) =>
      'Send this concern to $clientName\u2019s assigned dietitian? '
      'They will receive a notification and can join this conversation.';

  /// E4: label of the reason text field in the escalation dialog.
  static const escalateReasonLabel = 'Reason';

  /// E5: hint of the reason text field in the escalation dialog.
  static const escalateReasonHint = 'Why does this client need a dietitian?';

  /// E6: label of the escalation confirmation button.
  static const escalateConfirm = 'Escalate';

  /// E7: shown when the server confirms the escalation.
  static const escalationSuccess =
      'Escalated to the dietitian. They have been notified.';
}

/// Owner-approved Support Chat consent wording (Phase C, 2026-12-13).
/// Change only with the owner's approval; tests match it exactly.
abstract final class SupportChatConsentText {
  /// A1: the switch title.
  static const title = 'Share Support Chat';

  /// A2: under the switch while it is off.
  static const offDescription =
      'Your support staff can’t read or reply to your chat. You can still '
      'read your past messages.';

  /// A3: under the switch while it is on.
  static const onDescription =
      'Your assigned FitNep support staff can read and reply to your chat.';

  /// A4: shown with the switch.
  static const explanation =
      'Support Chat connects you with your assigned FitNep support staff. '
      'When this is on, they can read your messages and reply. Your dietitian '
      'and FitNep admins do not read your chat. Meal photos in the chat are '
      'shown to staff only when Share meal photos is also on.';

  /// A5: the confirmation before turning it off.
  static const turnOffTitle = 'Turn off Support Chat sharing?';
  static const turnOffMessage =
      'Your support staff will no longer be able to read or reply to your '
      'chat, and you won’t be able to send messages. Your chat history is '
      'kept and you can still read it. You can turn this back on at any time.';
  static const keepOn = 'Keep on';
  static const turnOff = 'Turn off';

  /// A6: added to the withdrawal note at the bottom of Privacy preferences.
  static const withdrawal =
      'Turning off Support Chat sharing stops new messages and removes your '
      'support staff’s access to the chat. Your chat history is not deleted '
      'and remains available to you.';
}
