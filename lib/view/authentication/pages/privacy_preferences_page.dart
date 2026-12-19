import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../model/shared/privacy_policy.dart';
import '../../../model/shared/support_chat_text.dart';
import '../../../model/authentication/privacy_preferences.dart';
import '../../../viewmodel/authentication/privacy_preferences_controller.dart';
import '../../shared/top_back_button.dart';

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

  /// Turning Support Chat sharing off asks first (A5); turning it on does not.
  /// Either way only `share_support_chat` is sent, and no history is deleted.
  Future<void> _setSupportChat(bool enabled) async {
    if (_isSaving || _isConfirming) return;
    if (!enabled) {
      _isConfirming = true;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('support_chat_turn_off_dialog'),
          title: const Text(SupportChatConsentText.turnOffTitle),
          content: const Text(SupportChatConsentText.turnOffMessage),
          actions: [
            TextButton(
              key: const ValueKey('support_chat_keep_on'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text(SupportChatConsentText.keepOn),
            ),
            TextButton(
              key: const ValueKey('support_chat_turn_off'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text(SupportChatConsentText.turnOff),
            ),
          ],
        ),
      );
      _isConfirming = false;
      if (confirmed != true || !mounted) return;
    }
    await _save(PrivacySharingCategory.supportChat, enabled);
  }

  Future<void> _save(PrivacySharingCategory category, bool enabled) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      await ref
          .read(privacyPreferencesControllerProvider.notifier)
          .setSharing(category, enabled);
    } catch (_) {
      if (mounted) {
        ref.invalidate(privacyPreferencesControllerProvider);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Could not confirm the change. Refreshing your choices.',
              ),
            ),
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

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Privacy preferences'),
        actions: [
          // An icon keeps the title readable at 320 px with large text; the
          // tooltip names it for screen readers.
          IconButton(
            tooltip: 'Privacy Policy',
            onPressed: () => context.pushNamed(AppRoutes.privacyPolicy),
            icon: const Icon(Icons.policy_outlined),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        child: preferences.when(
          skipLoadingOnRefresh: false,
          loading: () =>
              const FitLoadingState(label: 'Loading your privacy choices'),
          error: (error, stackTrace) => _LoadError(
            onRetry: () => ref.invalidate(privacyPreferencesControllerProvider),
          ),
          data: (value) => ListView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 40,
                color: theme.colorScheme.primary,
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
              if (_isSaving) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: 24),
              Card(
                key: const ValueKey('privacy_support_chat_card'),
                clipBehavior: Clip.antiAlias,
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
                      onChanged: _isSaving ? null : _setSupportChat,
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
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (category, icon, title) in _sharingOptions)
                      _PrivacyOption(
                        icon: icon,
                        title: title,
                        description: !value.isShared(category)
                            ? PrivacyPolicyText.privateVisibility
                            : category == PrivacySharingCategory.progressPhotos
                            ? 'Visible to you and your assigned dietitian.'
                            : PrivacyPolicyText.sharedVisibility,
                        value: value.isShared(category),
                        onChanged: _isSaving
                            ? null
                            : (enabled) => _save(category, enabled),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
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
          ),
        ),
      ),
    );
  }
}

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

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => FitErrorState(
    icon: Icons.privacy_tip_outlined,
    title: 'Privacy choices unavailable',
    message: 'Could not load your privacy choices.',
    onRetry: onRetry,
  );
}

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
