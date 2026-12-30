import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/public_navigation.dart';
import '../../../repo/authentication/registration_privacy.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../client/pages/step_history_deletion_page.dart';
import '../sign_out_to_welcome.dart';
import '../../../widgets/legal_links.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../widgets/auth_submit_button.dart';

const deleteStepHistoryKey = Key('privacy_delete_step_history');

class RegistrationPrivacyGate extends ConsumerWidget {
  const RegistrationPrivacyGate({required this.child, this.uid, super.key});
  final Widget child;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = this.uid ?? ref.watch(authenticationStateProvider).value?.uid;
    if (uid == null) {
      return const _PrivacyCheckPage();
    }
    final provider = registrationAcceptedProvider(uid);
    return ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const _PrivacyCheckPage(),
          error: (error, _) => _PrivacyCheckPage(
            errorMessage: _privacyError(error),
            onRetry: () => ref.invalidate(provider),
          ),
          data: (accepted) =>
              accepted ? child : _ConsentForm(key: ValueKey(uid), uid: uid),
        );
  }
}

String _privacyError(Object error) => switch (error) {
  TimeoutException() => 'The privacy check took too long. Please try again.',
  FirebaseFunctionsException(
    code: 'not-found' || 'unimplemented' || 'unavailable',
  ) =>
    'The privacy service is temporarily unavailable.',
  _ => 'Could not confirm your privacy policy acceptance.',
};

class _PrivacyCheckPage extends StatelessWidget {
  const _PrivacyCheckPage({this.errorMessage, this.onRetry});

  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(
      title: 'Privacy check',
      showBack: false,
      actions: [ThemeModeButton()],
    ),
    body: FitPageBody(
      maxWidth: AppLayout.formWidth,
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (errorMessage case final message?)
                FitErrorState(
                  title: 'Privacy check unavailable',
                  message: message,
                  onRetry: onRetry,
                )
              else
                const FitLoadingState(
                  label: 'Checking your privacy policy acceptance…',
                ),
              if (onRetry != null)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
                  child: Text(
                    'Your account is saved. You can try again here or sign in later to finish.',
                    textAlign: TextAlign.center,
                  ),
                ),
              TextButton(
                onPressed: () =>
                    context.pushPublicNamed(AppRoutes.privacyPolicy),
                child: const Text('Read Privacy Policy'),
              ),
              const _SwitchAccount(),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SwitchAccount extends ConsumerWidget {
  const _SwitchAccount({this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final action = ref.watch(authenticationControllerProvider);
    return TextButton(
      onPressed: !enabled || action.isLoading
          ? null
          : () async {
              final signedOut = await signOutToWelcome(context, ref);
              if (!signedOut && context.mounted) {
                ScaffoldMessenger.of(context).showMessage(
                  'Could not sign out. Please try again.',
                  tone: FitTone.danger,
                );
              }
            },
      style: action.pendingAction == AuthenticationAction.signOut
          ? TextButton.styleFrom(
              disabledForegroundColor: Theme.of(context).colorScheme.primary,
            )
          : null,
      child: AuthButtonLabel(
        label: 'Use another account',
        loadingLabel: 'Signing out…',
        loading: action.pendingAction == AuthenticationAction.signOut,
        spinnerSize: 14,
      ),
    );
  }
}

class _ConsentForm extends ConsumerStatefulWidget {
  const _ConsentForm({required this.uid, super.key});
  final String uid;
  @override
  ConsumerState<_ConsentForm> createState() => _ConsentFormState();
}

class _ConsentFormState extends ConsumerState<_ConsentForm> {
  bool _agreed = false;
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_busy ||
        !_agreed ||
        ref.read(authenticationControllerProvider).isLoading) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await acceptRegistrationPrivacy(
        ref.read(registrationPrivacyProvider),
        widget.uid,
        (age: null, guardianConfirmed: false),
      );
      if (mounted) ref.invalidate(registrationAcceptedProvider(widget.uid));
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not save your agreement. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FitAppBar(
      title: 'Complete registration',
      actions: const [ThemeModeButton()],
    ),
    body: FitPageScroll(
      maxWidth: AppLayout.formWidth,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Before you continue',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(width: 12),
            const WellnessIllustration(scene: WellnessScene.care, size: 76),
          ],
        ),
        const SizedBox(height: 12),
        const Text('Review our terms and how FitNep handles your data.'),
        const LegalLinks(),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'I agree to the Terms and Conditions and Privacy Policy',
          ),
          value: _agreed,
          onChanged: _busy
              ? null
              : (value) => setState(() => _agreed = value == true),
        ),
        if (_error case final error?) FitErrorText(error),
        const SizedBox(height: AppSpacing.sm),
        AuthSubmitButton(
          onPressed: _agreed && !_busy ? _save : null,
          label: 'Agree and continue',
          loadingLabel: 'Saving…',
          loading: _busy,
        ),
        _SwitchAccount(enabled: !_busy),
        const SizedBox(height: AppSpacing.section),
        FitSection(
          title: 'If you do not agree',
          children: [
            const Text(
              'You can still permanently delete the daily steps FitNep has '
              'saved for you, without accepting the Privacy Policy.',
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton(
              key: deleteStepHistoryKey,
              onPressed: _busy
                  ? null
                  : () => unawaited(
                      StepHistoryDeletionPage.open(
                        context,
                        clientId: widget.uid,
                        withoutPolicy: true,
                      ),
                    ),
              child: const Text('Delete my stored step history'),
            ),
          ],
        ),
      ],
    ),
  );
}
