import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/password_form_field.dart';
import '../../routes/app_routes.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../repo/authentication/password_recovery_service.dart';

// One compact layout for login, registration and recovery.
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
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(double.infinity, 52),
            shape: const StadiumBorder(),
            textStyle: base.textTheme.labelLarge?.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: base.appBarTheme.systemOverlayStyle ?? SystemUiOverlayStyle.dark,
        child: AppPage(
          alignment: Alignment.topCenter,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (showBackButton)
                    TextButton.icon(
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.goNamed(AppRoutes.welcome);
                        }
                      },
                      icon: const Icon(Icons.arrow_back, size: 20),
                      label: const Text('Back'),
                    ),
                  const Spacer(),
                  const FitNepWordmark(width: 40),
                  const ThemeModeButton(),
                ],
              ),
              const SizedBox(height: 12),
              GradientHeader(
                borderRadius: BorderRadius.circular(24),
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: base.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            description,
                            style: base.textTheme.bodyMedium?.copyWith(
                              color: base.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (MediaQuery.sizeOf(context).height > 600 &&
                        MediaQuery.viewInsetsOf(context).bottom == 0)
                      const ExcludeSemantics(
                        child: WellnessIllustration(
                          scene: WellnessScene.care,
                          size: 58,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FitCard(padding: const EdgeInsets.all(20), child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class RecoveryMessage extends StatelessWidget {
  const RecoveryMessage(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(
        message,
        style: TextStyle(
          color: Theme.of(context).colorScheme.error,
          height: 1.5,
        ),
      ),
    ),
  );
}

typedef RecoveryPasswordField = PasswordFormField;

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
    if (_busy || !_form.currentState!.validate()) return;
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
  Widget build(BuildContext context) => RecoveryPage(
    title: _sent ? 'Check your email' : 'Forgot password?',
    description: _sent ? PasswordRecoveryService.requestConfirmation : 'Enter your registered email address to get a secure password reset link.',
    child: _sent
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: () => context.pushNamed(AppRoutes.resetPassword),
                child: const Text('Use a reset link'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => setState(() {
                  _sent = false;
                  _email.clear();
                }),
                child: const Text('Try another email'),
              ),
            ],
          )
        : Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) RecoveryMessage(_error!),
                TextFormField(
                  controller: _email,
                  readOnly: _busy,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.email],
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    hintText: 'you@example.com',
                    prefixIcon: Icon(Icons.mail_outline),
                  ),
                  validator: PasswordRecoveryService.emailError,
                  onFieldSubmitted: (_) => _send(),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _send,
                  child: Text(_busy ? 'Sending…' : 'Send reset link'),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => context.pushNamed(AppRoutes.resetPassword),
                  child: const Text('Already have a reset link?'),
                ),
              ],
            ),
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
      await ref.read(passwordRecoveryProvider).verify(code);
      if (mounted) {
        setState(() {
          _code = code;
          _link.clear();
        });
      }
    } on RecoveryFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _invalidLink = error.invalidLink;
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
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(passwordRecoveryProvider).confirm(_code!, _password.text);
      if (!mounted) return;
      _clearSecrets();
      if (mounted) setState(() => _complete = true);
    } on RecoveryFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _invalidLink = error.invalidLink;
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
  Widget build(BuildContext context) => RecoveryPage(
    title: _complete
        ? 'Password updated'
        : _code == null
        ? 'Use your reset link'
        : 'Create a new password',
    description: _complete
        ? 'Sign in again with your new password.'
        : _code == null
        ? 'Copy the password reset link from your email and paste it below.'
        : 'Choose a unique password that meets your account security requirements.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) RecoveryMessage(_error!),
        if (_complete)
          FilledButton(
            onPressed: _busy
                ? null
                : _needsSignOut
                ? _finishSignOut
                : () => context.goNamed(AppRoutes.login),
            child: Text(
              _busy
                  ? 'Signing out…'
                  : _needsSignOut
                  ? 'Finish signing out'
                  : 'Back to login',
            ),
          )
        else if (_invalidLink)
          FilledButton(
            onPressed: () => context.goNamed(AppRoutes.forgotPassword),
            child: const Text('Request a new reset link'),
          )
        else if (_code == null) ...[
          TextField(
            controller: _link,
            readOnly: _busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Reset link or code',
              prefixIcon: Icon(Icons.link),
            ),
            onSubmitted: (_) => _verify(),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _verify,
            child: Text(_busy ? 'Checking…' : 'Continue'),
          ),
        ] else
          Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PasswordFormField(
                  controller: _password,
                  label: 'New password',
                  enabled: !_busy,
                  validator: (value) => value == null || value.isEmpty
                      ? 'Enter your new password.'
                      : null,
                ),
                const SizedBox(height: 16),
                PasswordFormField(
                  controller: _confirmation,
                  label: 'Confirm new password',
                  enabled: !_busy,
                  validator: (value) => value != _password.text
                      ? 'Your passwords do not match.'
                      : null,
                  onSubmitted: (_) => _reset(),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _reset,
                  child: Text(_busy ? 'Updating…' : 'Update password'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
