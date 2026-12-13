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
