import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/password_form_field.dart';
import '../../../widgets/pre_login_field_surface.dart';
import '../widgets/auth_submit_button.dart';
import '../../routes/app_routes.dart';
import '../../routes/public_navigation.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../repo/authentication/password_recovery_service.dart';
import '../widgets/auth_illustration.dart';
import '../widgets/auth_page.dart';
import '../../shared/motion_entrance.dart';

class RecoveryPage extends StatelessWidget {
  const RecoveryPage({
    super.key,
    required this.title,
    required this.description,
    required this.child,
    this.showBackButton = true,
  });

  final String title;
  final String description;
  final Widget child;
  final bool showBackButton;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    return Theme(
      data: base.copyWith(
        inputDecorationTheme: base.inputDecorationTheme.copyWith(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
        ),
      ),
      child: AuthPage(
        compact: true,
        showBackButton: showBackButton,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeading(title: title, description: description),
            const SizedBox(height: AppSpacing.lg),
            FitCard(child: child),
          ],
        ),
      ),
    );
  }
}

class RecoveryMessage extends StatelessWidget {
  const RecoveryMessage(this.message, {super.key});
  final String? message;

  @override
  Widget build(BuildContext context) => MotionSize(
    child: message != null
        ? Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            child: FitErrorText(message!),
          )
        : const SizedBox.shrink(),
  );
}

class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || !_validateRecoveryForm(_form)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(passwordRecoveryProvider).request(_email.text);
      if (mounted) setState(() => _sent = true);
    } on RecoveryFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'We couldn’t send your request. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _RecoveryScreen(
    icon: _sent ? Icons.mail_outline_rounded : Icons.lock_outline_rounded,
    title: _sent ? 'Check your email' : 'Forgot your password?',
    description: _sent
        ? PasswordRecoveryService.requestConfirmation
        : "Enter your email address and we'll send you instructions to reset "
              'your password.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sent) ...[
          Text(
            'When the email arrives, open the reset link or paste it into FitNep.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            onPressed: () => context.pushPublicNamed(AppRoutes.resetPassword),
            child: const Text('Use a reset link'),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => setState(() {
              _sent = false;
              _email.clear();
            }),
            child: const Text('Try another email'),
          ),
        ] else ...[
          RecoveryMessage(_error),
          Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            child: PreLoginFieldSurface(
              child: TextFormField(
                controller: _email,
                readOnly: _busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.email],
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Email address',
                  prefixIcon: Icon(Icons.mail_outline_rounded),
                ),
                validator: PasswordRecoveryService.emailError,
                onFieldSubmitted: (_) => _send(),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          AuthSubmitButton(
            loading: _busy,
            label: 'Send reset link',
            loadingLabel: 'Sending…',
            onPressed: _busy ? null : _send,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: _busy
                ? null
                : () => context.pushPublicNamed(AppRoutes.resetPassword),
            child: const Text('Already have a reset link?'),
          ),
        ],
        TextButton(
          onPressed: _busy ? null : () => context.goNamed(AppRoutes.login),
          child: const Text('Back to login'),
        ),
      ],
    ),
  );
}

class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key, this.initialLink});
  final String? initialLink;

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _link = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  Future<List<String>?>? _requirements;
  String? _code;
  String? _error;
  bool _busy = false;
  bool _invalidLink = false;
  bool _complete = false;
  bool _needsSignOut = false;

  @override
  void initState() {
    super.initState();
    final link = widget.initialLink;
    if (link != null) {
      _link.text = link;
      Future.microtask(_verify);
    }
  }

  @override
  void dispose() {
    _link.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (!mounted || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _invalidLink = false;
    });
    try {
      final code = PasswordRecoveryService.actionCode(_link.text);
      final recovery = ref.read(passwordRecoveryProvider);
      await recovery.verify(code);
      if (mounted) {
        setState(() {
          _code = code;
          _requirements = recovery.passwordRequirements();
          _link.clear();
        });
      }
    } on RecoveryFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _invalidLink = error.invalidLink;
          if (_invalidLink) _link.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'We couldn’t verify your link. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final code = _code;
    if (_busy || code == null || !_validateRecoveryForm(_form)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(passwordRecoveryProvider).confirm(code, _password.text);
      if (!mounted) return;
      _clearSecrets();
      setState(() => _complete = true);
    } on RecoveryFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _invalidLink = error.invalidLink;
          if (_invalidLink) _clearSecrets();
          if (error.passwordUpdated) {
            _clearSecrets();
            _complete = true;
            _needsSignOut = true;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'We couldn’t reset your password. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearSecrets() {
    _password.clear();
    _confirmation.clear();
    _link.clear();
    _code = null;
  }

  Future<void> _finishSignOut() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(passwordRecoveryProvider).clearLocalSession();
      if (mounted) setState(() => _needsSignOut = false);
    } on RecoveryFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, description, icon) = switch ((
      _complete,
      _invalidLink,
      _code,
    )) {
      (true, _, _) => (
        'Password updated',
        'Your password has been changed successfully.',
        Icons.check_rounded,
      ),
      (_, true, _) => (
        'Reset link unavailable',
        'Request a fresh link to reset your password.',
        Icons.link_off_rounded,
      ),
      (_, _, null) => (
        'Use your reset link',
        'Copy the password reset link from your email and paste it below.',
        Icons.link_rounded,
      ),
      _ => (
        'Create a new password',
        'Choose a new password for your FitNep account.',
        Icons.lock_outline_rounded,
      ),
    };
    const linkLabel = 'Reset link or code';
    final showLabelAbove = MediaQuery.textScalerOf(context).scale(16) >= 28;
    return PopScope(
      canPop: !_needsSignOut,
      child: _RecoveryScreen(
        title: title,
        description: description,
        icon: icon,
        showBackButton: !_complete,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RecoveryMessage(_error),
            if (_complete)
              AuthSubmitButton(
                loading: _busy,
                label: _needsSignOut ? 'Finish signing out' : 'Back to login',
                loadingLabel: 'Signing out…',
                onPressed: _busy
                    ? null
                    : _needsSignOut
                    ? _finishSignOut
                    : () => context.goNamed(AppRoutes.login),
              )
            else if (_invalidLink)
              FilledButton(
                onPressed: () => context.goNamed(AppRoutes.forgotPassword),
                child: const Text('Request a new reset link'),
              )
            else if (_code == null) ...[
              if (showLabelAbove) ...[
                const ExcludeSemantics(child: Text(linkLabel)),
                const SizedBox(height: AppSpacing.xs),
              ],
              Semantics(
                label: showLabelAbove ? linkLabel : null,
                child: PreLoginFieldSurface(
                  child: TextField(
                    controller: _link,
                    readOnly: _busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: showLabelAbove ? null : linkLabel,
                      prefixIcon: const Icon(Icons.link_rounded),
                    ),
                    onSubmitted: (_) => _verify(),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              AuthSubmitButton(
                loading: _busy,
                label: 'Continue',
                loadingLabel: 'Verifying…',
                onPressed: _busy ? null : _verify,
              ),
            ] else
              _passwordForm(),
          ],
        ),
      ),
    );
  }

  Widget _passwordForm() => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel,
    child: Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteractionIfError,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PasswordFormField(
            preLoginMotion: true,
            controller: _password,
            label: 'New password',
            enabled: !_busy,
            autofillHints: const [AutofillHints.newPassword],
            validator: (value) => value == null || value.isEmpty
                ? 'Enter your new password.'
                : null,
          ),
          const SizedBox(height: AppSpacing.md),
          PasswordFormField(
            preLoginMotion: true,
            controller: _confirmation,
            label: 'Confirm new password',
            enabled: !_busy,
            showPrefixIcon: false,
            autofillHints: const [AutofillHints.newPassword],
            validator: (value) =>
                value != _password.text ? 'Your passwords do not match.' : null,
            onSubmitted: (_) => _reset(),
          ),
          _matchingPasswords(),
          const SizedBox(height: AppSpacing.lg),
          FutureBuilder<List<String>?>(
            future: _requirements,
            builder: (context, snapshot) {
              final requirements = snapshot.data;
              return Text(
                requirements == null
                    ? 'FitNep checks your password against your account requirements.'
                    : '${requirements.join(', ')}.',
                style: Theme.of(context).textTheme.bodyMedium,
              );
            },
          ),
          const SizedBox(height: AppSpacing.xl),
          AuthSubmitButton(
            loading: _busy,
            label: 'Update password',
            loadingLabel: 'Updating password…',
            onPressed: _busy ? null : _reset,
          ),
        ],
      ),
    ),
  );

  Widget _matchingPasswords() => ListenableBuilder(
    listenable: Listenable.merge([_password, _confirmation]),
    builder: (context, _) {
      final matches =
          _confirmation.text.isNotEmpty && _confirmation.text == _password.text;
      final color = fitToneColors(context, FitTone.success).foreground;
      final feedback = matches
          ? Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  spacing: AppSpacing.xs,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      color: color,
                      size: AppSizes.iconSmall,
                    ),
                    Expanded(
                      child: Text(
                        'Passwords match',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : const SizedBox.shrink();
      return MotionSize(child: feedback);
    },
  );
}

class _RecoveryScreen extends StatelessWidget {
  const _RecoveryScreen({
    required this.title,
    required this.description,
    required this.icon,
    required this.child,
    this.showBackButton = true,
  });

  final String title;
  final String description;
  final IconData icon;
  final Widget child;
  final bool showBackButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InputDecorationTheme(
      data: theme.inputDecorationTheme.copyWith(errorMaxLines: 4),
      child: AuthPage(
        compact: true,
        showBackButton: showBackButton,
        child: MotionEntrance(
          key: ValueKey(title),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthIllustration(
                icon: icon,
                scaleIn: icon == Icons.check_rounded,
              ),
              const SizedBox(height: AppSpacing.lg),
              Semantics(
                liveRegion: true,
                child: AuthHeading(title: title, description: description),
              ),
              const SizedBox(height: AppSpacing.xl),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

bool _validateRecoveryForm(GlobalKey<FormState> form) {
  final invalid = form.currentState!.validateGranularly().firstOrNull;
  if (invalid == null) return true;
  revealAuthField(invalid.context);
  return false;
}
