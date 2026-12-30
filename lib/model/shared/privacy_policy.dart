/// Keep it the same as `privacyPolicyVersion` in
/// functions/src/privacy_policy_acceptance.ts. Raising it asks every client to
/// accept again.
const privacyPolicyVersion = '3';

abstract final class PrivacyPolicyText {
  static const recordAccess =
      'You can view your saved records. Your current assigned FitNep team '
      'includes your dietitian and any explicitly assigned support staff or '
      'admin. They can view only the categories you choose to share, and '
      'admins can never view your device activity. '
      'Other clients and unassigned team members cannot view your private records.';
  static const sharingIntroduction =
      'Choose what your assigned FitNep team can view. Each choice is off '
      'until you turn it on.';
  static const sharedVisibility =
      'Visible to you and your assigned FitNep team.';
  static const privateVisibility = 'Visible only to you.';
  static const activityStorage =
      'Connecting your phone’s step count is optional. If you connect it, '
      'FitNep saves your daily step totals on its servers so that you can see '
      'your history. They are saved even while Share device activity is off.';
  static const activitySharing =
      'While Share device activity is off, only you can view your step '
      'history. If you turn it on, your assigned dietitian and assigned '
      'support staff can view all of it, including days from before you '
      'turned it on.';
  static const activityDeletion =
      'FitNep keeps your step history until you permanently delete it. '
      'Deleting removes every saved day and cannot be undone.';
  static const withdrawal =
      'Turning off photo sharing stops new collection and removes your '
      'assigned team’s access. Turning off activity sharing also removes '
      'their access, but your step history is kept and still saved for you. '
      'Your saved records remain available to you. '
      'Turning off nutrition sharing keeps your manually entered logs private.';
}
