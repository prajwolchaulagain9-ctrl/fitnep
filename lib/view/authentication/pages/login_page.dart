import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routes/app_routes.dart';
import '../../routes/public_navigation.dart';
import '../../shared/role_home.dart';
import '../../shared/motion_entrance.dart';
import '../../../widgets/legal_links.dart';
import '../../../widgets/password_form_field.dart';
import '../../../widgets/pre_login_field_surface.dart';
import '../widgets/auth_submit_button.dart';
import '../../../repo/authentication/password_recovery_service.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/google_sign_in_button.dart';
import '../widgets/auth_page.dart';
import 'password_recovery_pages.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordController = TextEditingController();
  bool _rememberMe = false;

  @override
  void dispose() {
    _emailController.dispose();
    _emailFocus.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final action = ref.read(authenticationControllerProvider);
    if (action.isLoading) return;
    FocusScope.of(context).unfocus();
    final invalid = _formKey.currentState!.validateGranularly().firstOrNull;
    if (invalid != null) {
      revealAuthField(invalid.context);
      return;
    }

    final signedIn = await ref
        .read(authenticationControllerProvider.notifier)
        .signIn(
          email: _emailController.text,
          password: _passwordController.text,
          rememberSession: _rememberMe,
        );
    if (!mounted) return;
    if (signedIn) {
      TextInput.finishAutofillContext();
    } else if (ref.read(authenticationControllerProvider).errorCode ==
        'invalid-credential') {
      // Keep the password for a temporary network failure so the user can
      // retry without retyping it.
      _passwordController.clear();
    }
  }

  void _clearError() {
    ref.read(authenticationControllerProvider.notifier).clearError();
  }

  void _setRememberMe(bool value) {
    _clearError();
    setState(() => _rememberMe = value);
  }

  @override
  Widget build(BuildContext context) {
    final action = ref.watch(authenticationControllerProvider);

    return AuthPage(
      enterHeader: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MotionEntrance(
            offset: Offset.zero,
            child: RoleGreeting(
              name: null,
              greetingKey: const Key('login_greeting'),
              onLoginTap: _emailFocus.requestFocus,
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          MotionEntrance(
            delay: AppMotion.stagger,
            child: _form(context, action),
          ),
        ],
      ),
    );
  }

  Widget _form(BuildContext context, AuthenticationActionState action) {
    final busy = action.isLoading;
    return AutofillGroup(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (action.errorMessage case final message?
                when action.isNetworkFailure) ...[
              FitErrorText(message),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: busy ? null : _submit,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
            ] else
              RecoveryMessage(action.errorMessage),
            PreLoginFieldSurface(
              child: TextFormField(
                controller: _emailController,
                focusNode: _emailFocus,
                readOnly: busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Email address',
                  hintText: 'you@example.com',
                  prefixIcon: Icon(Icons.mail_outline_rounded),
                ),
                validator: PasswordRecoveryService.emailError,
                onChanged: (_) => _clearError(),
              ),
            ),
            const SizedBox(height: 12),
            PasswordFormField(
              preLoginMotion: true,
              controller: _passwordController,
              label: 'Password',
              enabled: !busy,
              autofillHints: const [AutofillHints.password],
              validator: (value) => value == null || value.isEmpty
                  ? 'Enter your password.'
                  : null,
              onChanged: (_) => _clearError(),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                MergeSemantics(
                  child: InkWell(
                    borderRadius: AppRadius.medium,
                    canRequestFocus: false,
                    excludeFromSemantics: true,
                    onTap: busy ? null : () => _setRememberMe(!_rememberMe),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _rememberMe,
                          onChanged: busy
                              ? null
                              : (value) => _setRememberMe(value ?? false),
                        ),
                        const Flexible(child: Text('Remember me')),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => context.pushPublicNamed(AppRoutes.forgotPassword),
                  child: const Text('Forgot password?'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AuthSubmitButton(
              onPressed: busy ? null : _submit,
              label: 'Log in',
              loadingLabel: 'Logging in…',
              loading: action.pendingAction == AuthenticationAction.login,
            ),
            const AuthenticationDivider(),
            GoogleSignInButton(
              isLoading:
                  action.pendingAction == AuthenticationAction.googleLogin,
              onPressed: busy
                  ? null
                  : () => ref
                        .read(authenticationControllerProvider.notifier)
                        .signInWithGoogle(rememberSession: _rememberMe),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Flexible(child: Text("Don't have an account?")),
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          _clearError();
                          context.pushPublicNamed(AppRoutes.signup);
                        },
                  child: const Text('Sign up'),
                ),
              ],
            ),
            const LegalLinks(),
          ],
        ),
      ),
    );
  }
}
