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

  /// C4: above the message box while sharing is on under the earlier wording.
  static const consentUpdate =
      'Our Support Chat sharing terms have changed. Your support staff can '
      'still read and reply. Your dietitian can’t see anything shared from '
      'this chat until you agree.';
  static const consentUpdateAction = 'Review the change';

  /// E1–E6: staff share a concern with the assigned dietitian.
  static const escalateTitle = 'Escalate to dietitian';
  static const escalateMessage =
      'The client’s assigned dietitian will see this reason and the messages '
      'you select, not the rest of the chat. The client is notified and can '
      'read the reason, so write it clearly and respectfully.';
  static const escalateReasonLabel = 'Reason for escalation';
  static const escalateMessagesTitle = 'Messages to share';
  static const escalateMessagesHelp =
      'Optional. Only text messages from the client can be shared. To choose '
      'an older one, load it in the chat first.';
  static const escalateNoMessages =
      'No client text messages are loaded in this chat.';

  /// E7–E11: what the client reads about a shared concern.
  static const sharedTitle = 'Shared with your dietitian';
  static const sharedReasonTitle = 'Why support staff asked for help';
  static const sharedOpen =
      'Your dietitian can see this reason, the messages support staff '
      'selected, replies you send directly to your dietitian, and their own '
      'messages. They can’t see the rest of your chat.';
  static const sharedPaused =
      'Your dietitian can’t see this until you agree to the updated Support '
      'Chat sharing terms in Privacy preferences.';
  static const sharedEnded =
      'This has ended. Your dietitian can no longer see anything from your '
      'chat.';

  /// E12: a dietitian opens a concern that ended or was never theirs.
  static const concernUnavailable =
      'You can’t view this concern. It may be resolved or closed, the client '
      'may have changed their sharing, or you may no longer be their '
      'dietitian.';
}

/// The version of [SupportChatConsentText] a client agrees to when they turn
/// sharing on. Must match `supportChatConsentVersion` in
/// `functions/src/privacy_preferences_repository.ts`; raise both when the
/// wording changes what is shared or with whom, so clients are asked again.
const supportChatConsentVersion = 2;

/// Support Chat consent wording, version 2: the team's decisions of 2026-12-24
/// on what the assigned dietitian sees. Change only with the owner's approval;
/// tests match it exactly.
abstract final class SupportChatConsentText {
  /// A1: the switch title.
  static const title = 'Share Support Chat';

  /// A2: under the switch while it is off.
  static const offDescription =
      'Your support staff and dietitian can’t read or reply to your chat. You '
      'can still read your past messages.';

  /// A3: under the switch while it is on.
  static const onDescription =
      'Your assigned FitNep support staff can read and reply to your chat. '
      'Your assigned dietitian sees only what is shared with them.';

  /// A4: shown with the switch.
  static const explanation =
      'Support Chat connects you with your assigned FitNep support staff. '
      'When this is on, they can read your messages and reply.\n\n'
      'If support staff need your assigned dietitian’s help, they can share a '
      'concern with them. Your dietitian then sees only the reason written by '
      'support staff, the messages support staff select, replies you send '
      'directly to your dietitian, and their own messages. They don’t see the '
      'rest of your chat, staff messages, photos or files.\n\n'
      'We notify you each time, and you can read the reason in Support Chat. '
      'Your dietitian’s access ends when the concern is resolved or you turn '
      'this off. FitNep admins do not read your chat. Meal photos in the chat '
      'are shown to staff only when Share meal photos is also on.';

  /// A7: sharing is on, but under the wording before version 2.
  static const updateTitle = 'Please review this change';
  static const updateMessage =
      'You turned this on before we explained what your dietitian can see. '
      'Read the details below. Until you agree, nothing from your chat is '
      'shared with your dietitian. If you don’t agree, you can leave this as '
      'it is or turn sharing off.';
  static const updateAgree = 'I agree';

  /// A5: the confirmation before turning it off.
  static const turnOffTitle = 'Turn off Support Chat sharing?';
  static const turnOffMessage =
      'Your support staff and dietitian will no longer be able to read or '
      'reply to your chat, and you won’t be able to send messages. Any concern '
      'shared with your dietitian is closed. Your chat history is kept and you '
      'can still read it. You can turn this back on at any time.';
  static const keepOn = 'Keep on';
  static const turnOff = 'Turn off';

  /// A6: added to the withdrawal note at the bottom of Privacy preferences.
  static const withdrawal =
      'Turning off Support Chat sharing stops new messages and removes your '
      'support staff’s and dietitian’s access to the chat. Any concern shared '
      'with your dietitian is closed and does not reopen if you turn sharing '
      'on again. Your chat history is not deleted and remains available to '
      'you.';
}
