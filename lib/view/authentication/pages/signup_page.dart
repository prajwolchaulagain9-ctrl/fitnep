import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../shared/motion_entrance.dart';
import '../../../widgets/legal_links.dart';
import '../../../widgets/password_form_field.dart';
import '../../../widgets/pre_login_field_surface.dart';
import '../widgets/auth_submit_button.dart';
import '../../../repo/authentication/password_recovery_service.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/auth_page.dart';
import '../widgets/google_sign_in_button.dart';
import 'password_recovery_pages.dart';

class SignupPage extends ConsumerStatefulWidget {
  const SignupPage({this.animateHeader = true, super.key});

  final bool animateHeader;
  @override
  ConsumerState<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends ConsumerState<SignupPage> {
  static const _minimumPasswordLength = 8;
  final _form = GlobalKey<FormState>();
  final _agreement = GlobalKey();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _confirmation = TextEditingController();
  bool _agreed = false;
  String? _consentError;

  @override
  void dispose() {
    for (final controller in [_name, _email, _password, _confirmation]) {
      controller.dispose();
    }
    _passwordFocus.dispose();
    super.dispose();
  }

  void _clearError([String? value]) =>
      ref.read(authenticationControllerProvider.notifier).clearError();

  bool _checkAgreement() {
    if (_agreed) return true;
    setState(
      () => _consentError =
          'Agree to the Terms and Conditions and Privacy Policy to continue.',
    );
    return false;
  }

  Future<void> _submit() async {
    if (ref.read(authenticationControllerProvider).isLoading) return;
    FocusScope.of(context).unfocus();
    final invalid = _form.currentState!.validateGranularly();
    final agreed = _checkAgreement();
    if (invalid.isNotEmpty || !agreed) {
      _scrollTo(invalid.firstOrNull?.context ?? _agreement.currentContext);
      return;
    }
    final created = await ref
        .read(authenticationControllerProvider.notifier)
        .signUp(
          name: _name.text,
          email: _email.text,
          password: _password.text,
          consent: (age: null, guardianConfirmed: false),
        );
    if (created && mounted) TextInput.finishAutofillContext();
  }

  Future<void> _google() async {
    if (ref.read(authenticationControllerProvider).isLoading) return;
    if (!_checkAgreement()) {
      _scrollTo(_agreement.currentContext);
      return;
    }
    await ref
        .read(authenticationControllerProvider.notifier)
        .signInWithGoogle(
          rememberSession: true,
          consent: (age: null, guardianConfirmed: false),
        );
  }

  void _scrollTo(BuildContext? target) {
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        alignment: .12,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.medium,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final action = ref.watch(authenticationControllerProvider);
    final routeAnimation =
        !widget.animateHeader || MediaQuery.disableAnimationsOf(context)
        ? kAlwaysCompleteAnimation
        : ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    final heading = routeAnimation.drive(
      CurveTween(curve: const Interval(0, .78, curve: AppMotion.easeOut)),
    );
    final form = routeAnimation.drive(
      CurveTween(curve: const Interval(.12, 1, curve: AppMotion.easeOut)),
    );
    return AuthPage(
      compact: true,
      transition: routeAnimation.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FadeTransition(
            opacity: heading,
            child: Column(
              spacing: AppSpacing.xs,
              children: [
                const AuthHeading(
                  title: 'Create your account',
                  description: 'Sign up to create your FitNep account.',
                ),
                Text(
                  'If you sign up with email, we’ll ask you to verify it.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          AnimatedBuilder(
            animation: form,
            builder: (context, child) => Opacity(
              opacity: form.value,
              alwaysIncludeSemantics: true,
              child: Transform.translate(
                offset: Offset(
                  (Directionality.of(context) == TextDirection.rtl ? -8 : 8) *
                      (1 - form.value),
                  8 * (1 - form.value),
                ),
                child: child,
              ),
            ),
            child: _formContent(context, action),
          ),
        ],
      ),
    );
  }

  Widget _formContent(BuildContext context, AuthenticationActionState action) {
    final busy = action.isLoading;
    return AutofillGroup(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RecoveryMessage(action.errorMessage),
            PreLoginFieldSurface(
              child: TextFormField(
                controller: _name,
                readOnly: busy,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.name],
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter your name.'
                    : value.trim().length > 100
                    ? 'Use 100 characters or fewer.'
                    : null,
                onChanged: _clearError,
              ),
            ),
            const SizedBox(height: 12),
            PreLoginFieldSurface(
              child: TextFormField(
                controller: _email,
                readOnly: busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [
                  AutofillHints.email,
                  AutofillHints.username,
                ],
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Email address',
                  hintText: 'you@example.com',
                  prefixIcon: Icon(Icons.mail_outline_rounded),
                ),
                validator: PasswordRecoveryService.emailError,
                onChanged: _clearError,
              ),
            ),
            const SizedBox(height: 12),
            PasswordFormField(
              preLoginMotion: true,
              controller: _password,
              focusNode: _passwordFocus,
              label: 'Password',
              enabled: !busy,
              autofillHints: const [AutofillHints.newPassword],
              validator: (value) =>
                  value == null || value.length < _minimumPasswordLength
                  ? 'Use at least $_minimumPasswordLength characters.'
                  : null,
              onChanged: _clearError,
            ),
            const SizedBox(height: 12),
            PasswordFormField(
              preLoginMotion: true,
              controller: _confirmation,
              label: 'Confirm password',
              enabled: !busy,
              autofillHints: const [AutofillHints.newPassword],
              validator: (value) => value == null || value.isEmpty
                  ? 'Confirm your password.'
                  : value != _password.text
                  ? 'Passwords do not match.'
                  : null,
              onChanged: _clearError,
              onSubmitted: (_) => _submit(),
            ),
            _passwordFeedback(),
            const SizedBox(height: 8),
            KeyedSubtree(
              key: _agreement,
              child: CheckboxListTile(
                key: const Key('signup_agreement'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'I agree to the Terms and Conditions and Privacy Policy',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                value: _agreed,
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        _agreed = value == true;
                        _consentError = null;
                      }),
              ),
            ),
            RecoveryMessage(_consentError),
            const LegalLinks(),
            const SizedBox(height: 8),
            AuthSubmitButton(
              onPressed: busy ? null : _submit,
              label: 'Create account',
              loadingLabel: 'Creating account…',
              loading:
                  action.pendingAction == AuthenticationAction.registration,
            ),
            const AuthenticationDivider(),
            GoogleSignInButton(
              isLoading:
                  action.pendingAction ==
                  AuthenticationAction.googleRegistration,
              onPressed: busy ? null : _google,
            ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Already have an account?'),
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          _clearError();
                          context.goNamed(AppRoutes.login);
                        },
                  child: const Text('Log in'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _passwordFeedback() => ListenableBuilder(
    listenable: Listenable.merge([_password, _confirmation, _passwordFocus]),
    builder: (context, _) {
      final show =
          _passwordFocus.hasFocus ||
          _password.text.isNotEmpty ||
          _confirmation.text.isNotEmpty;
      return MotionSize(
        child: !show
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.xxs,
                  children: [
                    _requirement(
                      context,
                      'At least $_minimumPasswordLength characters',
                      _password.text.length >= _minimumPasswordLength,
                    ),
                    if (_confirmation.text.isNotEmpty &&
                        _confirmation.text == _password.text)
                      _requirement(context, 'Passwords match', true),
                  ],
                ),
              ),
      );
    },
  );

  Widget _requirement(BuildContext context, String text, bool satisfied) {
    final theme = Theme.of(context);
    final color = satisfied
        ? fitToneColors(context, FitTone.success).foreground
        : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      label: satisfied ? '$text, satisfied' : '$text, required',
      excludeSemantics: true,
      child: Row(
        spacing: AppSpacing.xs,
        children: [
          AnimatedSwitcher(
            duration: AppMotion.duration(context, AppMotion.fast),
            switchInCurve: AppMotion.easeOut,
            child: Icon(
              satisfied
                  ? Icons.check_circle_outline_rounded
                  : Icons.radio_button_unchecked_rounded,
              key: ValueKey(satisfied),
              color: color,
              size: AppSizes.iconSmall,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
