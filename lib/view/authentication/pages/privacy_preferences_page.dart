import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../model/shared/privacy_policy.dart';
import '../../../model/shared/support_chat_text.dart';
import '../../../model/authentication/privacy_preferences.dart';
import '../../../viewmodel/authentication/privacy_preferences_controller.dart';

class PrivacyPreferencesPage extends ConsumerStatefulWidget {
  const PrivacyPreferencesPage({super.key});

  @override
  ConsumerState<PrivacyPreferencesPage> createState() =>
      _PrivacyPreferencesPageState();
}

class _PrivacyPreferencesPageState
    extends ConsumerState<PrivacyPreferencesPage> {
  bool _isSaving = false;
  bool _isConfirming = false;

  /// Turning Support Chat sharing off asks first (A5); turning it on agrees to
  /// the wording shown beside the switch. No history is deleted.
  Future<void> _setSupportChat(bool enabled) async {
    if (_isSaving ||
        _isConfirming ||
        ref.read(privacyPreferencesControllerProvider).isLoading) {
      return;
    }
    if (!enabled) {
      _isConfirming = true;
      final confirmed = await confirmAction(
        context,
        dialogKey: const ValueKey('support_chat_turn_off_dialog'),
        cancelKey: const ValueKey('support_chat_keep_on'),
        confirmKey: const ValueKey('support_chat_turn_off'),
        title: SupportChatConsentText.turnOffTitle,
        message: SupportChatConsentText.turnOffMessage,
        cancelLabel: SupportChatConsentText.keepOn,
        confirmLabel: SupportChatConsentText.turnOff,
      );
      _isConfirming = false;
      if (!confirmed || !mounted) return;
    }
    await _save(PrivacySharingCategory.supportChat, enabled);
  }

  Future<void> _save(PrivacySharingCategory category, bool enabled) async {
    if (_isSaving ||
        _isConfirming ||
        ref.read(privacyPreferencesControllerProvider).isLoading) {
      return;
    }
    setState(() => _isSaving = true);

    try {
      await ref
          .read(privacyPreferencesControllerProvider.notifier)
          .setSharing(category, enabled);
    } catch (_) {
      if (mounted) {
        ref.invalidate(privacyPreferencesControllerProvider);
        ScaffoldMessenger.of(context).showMessage(
          'Could not confirm the change. Refreshing your choices.',
          tone: FitTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preferences = ref.watch(privacyPreferencesControllerProvider);
    final busy = _isSaving || preferences.isLoading;

    return Scaffold(
      appBar: FitAppBar(
        title: 'Privacy preferences',
        actions: [
          // An icon keeps the title readable at 320 px with large text; the
          // tooltip names it for screen readers.
          IconButton(
            tooltip: 'Privacy Policy',
            onPressed: () => context.pushNamed(AppRoutes.privacyPolicy),
            icon: const Icon(Icons.policy_outlined),
          ),
        ],
      ),
      body: preferences.when(
        loading: () =>
            const FitLoadingState(label: 'Loading your privacy choices'),
        error: (error, stackTrace) => FitErrorState(
          icon: Icons.privacy_tip_outlined,
          title: 'Privacy choices unavailable',
          message: 'Could not load your privacy choices.',
          onRetry: () => ref.invalidate(privacyPreferencesControllerProvider),
        ),
        data: (value) => Stack(
          children: [
            _choices(theme, value, busy),
            if (busy)
              PositionedDirectional(
                start: 0,
                end: 0,
                top: 0,
                child: IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    label: _isSaving
                        ? 'Saving your choices'
                        : 'Refreshing your choices',
                    excludeSemantics: true,
                    child: MediaQuery.disableAnimationsOf(context)
                        ? SizedBox(
                            height: AppSpacing.hairline,
                            child: ColoredBox(color: theme.colorScheme.primary),
                          )
                        : const LinearProgressIndicator(
                            minHeight: AppSpacing.hairline,
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _choices(ThemeData theme, PrivacyPreferences value, bool busy) =>
      FitPageList(
        children: [
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: IconBadge(
              icon: Icons.verified_user_outlined,
              size: AppSizes.badgeLarge,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'You’re in control',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            PrivacyPolicyText.sharingIntroduction,
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 12),
          const Text(PrivacyPolicyText.recordAccess),
          const SizedBox(height: 24),
          FitCard(
            key: const ValueKey('privacy_support_chat_card'),
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PrivacyOption(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: SupportChatConsentText.title,
                  description: value.shareSupportChat
                      ? SupportChatConsentText.onDescription
                      : SupportChatConsentText.offDescription,
                  value: value.shareSupportChat,
                  onChanged: busy ? null : _setSupportChat,
                ),
                if (value.supportChatNeedsReview)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: FitNotice(
                      key: const ValueKey('support_chat_consent_update'),
                      tone: FitTone.warning,
                      title: SupportChatConsentText.updateTitle,
                      message: SupportChatConsentText.updateMessage,
                      action: OutlinedButton(
                        key: const ValueKey('support_chat_consent_agree'),
                        onPressed: busy ? null : () => _setSupportChat(true),
                        child: const Text(SupportChatConsentText.updateAgree),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text(
                    SupportChatConsentText.explanation,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FitCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (category, icon, title) in _sharingOptions)
                  _PrivacyOption(
                    icon: icon,
                    title: title,
                    description: category == PrivacySharingCategory.activityData
                        ? value.shareActivityData
                              ? activitySharedDescription
                              : activityPrivateDescription
                        : !value.isShared(category)
                        ? PrivacyPolicyText.privateVisibility
                        : category == PrivacySharingCategory.progressPhotos
                        ? 'Visible to you and your assigned dietitian.'
                        : PrivacyPolicyText.sharedVisibility,
                    value: value.isShared(category),
                    onChanged: busy
                        ? null
                        : (enabled) => _save(category, enabled),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            PrivacyPolicyText.activitySharing,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            PrivacyPolicyText.withdrawal,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            SupportChatConsentText.withdrawal,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
}

/// Who can see the step history. Admins never can, unlike other categories, so
/// "your assigned FitNep team" would say too much.
const activitySharedDescription =
    'Visible to you, your assigned dietitian and your assigned support staff.';
const activityPrivateDescription =
    'Visible only to you. Your step history is still kept for you.';

const _sharingOptions = [
  (
    PrivacySharingCategory.nutritionRecords,
    Icons.restaurant_outlined,
    'Share nutrition records',
  ),
  (
    PrivacySharingCategory.mealAdherence,
    Icons.event_available_outlined,
    'Share meal adherence',
  ),
  (
    PrivacySharingCategory.mealPhotos,
    Icons.photo_camera_outlined,
    'Share meal photos',
  ),
  (
    PrivacySharingCategory.progressPhotos,
    Icons.photo_library_outlined,
    'Share progress photos',
  ),
  (
    PrivacySharingCategory.activityData,
    Icons.directions_walk_outlined,
    'Share device activity',
  ),
];

class _PrivacyOption extends StatelessWidget {
  const _PrivacyOption({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(description),
      value: value,
      onChanged: onChanged,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    );
  }
}
