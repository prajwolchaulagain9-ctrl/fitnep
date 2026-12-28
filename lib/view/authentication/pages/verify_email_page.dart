import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routes/app_routes.dart';
import '../../routes/public_navigation.dart';
import '../../../repo/authentication/authentication_service.dart';
import '../../../repo/authentication/email_verification_service.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../sign_out_to_welcome.dart';
import '../widgets/auth_illustration.dart';
import '../widgets/auth_page.dart';
import '../widgets/auth_submit_button.dart';
import '../widgets/verification_code_field.dart';
import '../../shared/motion_entrance.dart';

enum _VerificationAction { send, resend, sendLink, verify }

class VerifyEmailPage extends ConsumerStatefulWidget {
  const VerifyEmailPage({super.key});

  @override
  ConsumerState<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends ConsumerState<VerifyEmailPage> {
  final _code = TextEditingController();
  Timer? _timer;
  DateTime? _resendAt;
  int _remaining = 0;
  _VerificationAction? _pending;
  bool _sent = false;
  bool _usingLink = false;
  bool _deliveryFailed = false;
  bool _invalidCode = false;
  int _incorrectAttempts = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _send();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _remaining = seconds;
    _resendAt = DateTime.now().add(Duration(seconds: seconds));
    _timer?.cancel();
    if (seconds == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(
        () => _remaining =
            ((_resendAt!.difference(DateTime.now()).inMilliseconds + 999) ~/
                    1000)
                .clamp(0, 3600),
      );
      if (_remaining == 0) timer.cancel();
    });
  }

  Future<void> _send({bool resend = false, bool useLink = false}) async {
    if (_pending != null ||
        ref.read(authenticationControllerProvider).isLoading ||
        (!useLink && _remaining > 0)) {
      return;
    }
    setState(() {
      _pending = useLink
          ? _VerificationAction.sendLink
          : resend
          ? _VerificationAction.resend
          : _VerificationAction.send;
      _error = null;
      _invalidCode = false;
    });
    try {
      final service = ref.read(emailVerificationServiceProvider);
      final delivery = _usingLink || useLink
          ? await service.sendVerificationLink()
          : await service.sendCode(resend: resend);
      if (!mounted) return;
      if (delivery.emailVerified) {
        await _continueAfterVerification();
        return;
      }
      _code.clear();
      setState(() {
        _sent = true;
        _usingLink = delivery.usesVerificationLink;
        _deliveryFailed = false;
        _startCooldown(delivery.resendAfterSeconds);
      });
    } on EmailVerificationFailure catch (error) {
      if (mounted) {
        setState(() {
          _deliveryFailed = true;
          _error = error.message;
          if (error.retryAfterSeconds case final int seconds) {
            _startCooldown(seconds);
          }
        });
      }
    } on AuthenticationFailure catch (error) {
      if (mounted) {
        setState(() {
          _deliveryFailed = true;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _deliveryFailed = true;
          _error = 'We couldn\u2019t send your email. Please try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _verify() async {
    if (_pending != null ||
        ref.read(authenticationControllerProvider).isLoading) {
      return;
    }
    if (!_usingLink && _code.text.length != VerificationCodeField.length) {
      setState(() => _invalidCode = true);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _pending = _VerificationAction.verify;
      _error = null;
      _invalidCode = false;
    });
    try {
      final service = ref.read(emailVerificationServiceProvider);
      if (_usingLink) {
        if (!await service.checkVerificationLink()) {
          throw const AuthenticationFailure(
            'Open the verification link in your email, then try again.',
          );
        }
      } else {
        await service.verifyCode(_code.text);
      }
      if (!mounted) return;
      await _continueAfterVerification();
    } on AuthenticationFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          if (!_usingLink && error.code == 'invalid-argument') {
            _invalidCode = true;
            _incorrectAttempts++;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = 'We couldn\u2019t verify your email. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _continueAfterVerification() async {
    await ref
        .read(emailVerificationRefreshProvider.notifier)
        .refreshAfterConfirmation();
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(authenticationStateProvider).value?.email;
    final action = ref.watch(authenticationControllerProvider);
    final busy = _pending != null || action.isLoading;
    final error = _error ?? action.errorMessage;
    final theme = Theme.of(context);
    final deliveryType = _usingLink ? 'link' : 'code';
    return AuthPage(
      compact: true,
      showBackButton: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AuthIllustration(
            icon: _usingLink
                ? Icons.mark_email_read_outlined
                : Icons.mail_outline_rounded,
          ),
          const SizedBox(height: AppSpacing.lg),
          AuthHeading(
            title: 'Verify your email',
            description: !_sent
                ? 'Confirm your email address to finish registration.'
                : _usingLink
                ? 'Open the verification link we sent to'
                : "We've sent a 6-digit verification code to",
          ),
          if (email != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              email,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (_sent) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _usingLink
                  ? 'Return here after opening the link.'
                  : 'Enter the code below to verify your account.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: AppSpacing.xxl),
          if (!_usingLink) ...[
            VerificationCodeField(
              controller: _code,
              readOnly: busy,
              hasError: _invalidCode,
              incorrectAttempts: _incorrectAttempts,
              onChanged: (_) {
                if (_error != null || _invalidCode) {
                  setState(() {
                    _error = null;
                    _invalidCode = false;
                  });
                }
              },
              onSubmitted: (_) => _verify(),
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
          MotionSize(
            child: Column(
              children: [
                if (_invalidCode &&
                    _code.text.length != VerificationCodeField.length)
                  const Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.md),
                    child: FitErrorText(
                      'Enter the 6-digit code from your email.',
                    ),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: FitErrorText(error),
                  ),
              ],
            ),
          ),
          AuthSubmitButton(
            onPressed: busy ? null : _verify,
            label: _usingLink ? 'I verified my email' : 'Verify email',
            loading: _pending == _VerificationAction.verify,
            loadingLabel: 'Verifying…',
          ),
          const SizedBox(height: AppSpacing.lg),
          if (_sent)
            Text(
              "Didn't receive the $deliveryType?",
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.tapTarget),
            child: Center(
              child: MotionEntrance(
                key: ValueKey(_remaining > 0),
                duration: AppMotion.fast,
                offset: Offset.zero,
                child: _remaining > 0
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.md,
                        ),
                        child: Text(
                          'Resend $deliveryType in ${_remaining}s',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      )
                    : _deliveryButton(
                        onPressed: busy ? null : () => _send(resend: _sent),
                        label: _sent
                            ? 'Resend $deliveryType'
                            : 'Send verification email',
                        loading:
                            _pending == _VerificationAction.send ||
                            _pending == _VerificationAction.resend,
                      ),
              ),
            ),
          ),
          if (_pending == _VerificationAction.sendLink ||
              (!_usingLink &&
                  (_deliveryFailed || _error != null) &&
                  _remaining == 0))
            Center(
              child: _deliveryButton(
                onPressed: busy ? null : () => _send(useLink: true),
                label: 'Send a verification link instead',
                loading: _pending == _VerificationAction.sendLink,
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpacing.xs,
            children: [
              TextButton(
                onPressed: () =>
                    context.pushPublicNamed(AppRoutes.privacyPolicy),
                child: const Text('Read Privacy Policy'),
              ),
              TextButton(
                onPressed: busy ? null : () => signOutToWelcome(context, ref),
                child: const Text('Use another account'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _deliveryButton({
    required VoidCallback? onPressed,
    required String label,
    required bool loading,
  }) => TextButton(
    onPressed: onPressed,
    style: loading
        ? TextButton.styleFrom(
            disabledForegroundColor: Theme.of(context).colorScheme.primary,
          )
        : null,
    child: AuthButtonLabel(
      label: label,
      loadingLabel: 'Sending…',
      loading: loading,
      spinnerSize: 14,
    ),
  );
}

class EmailVerificationSuccessPage extends StatelessWidget {
  const EmailVerificationSuccessPage({this.recoveryAction, super.key});

  final Widget? recoveryAction;

  @override
  Widget build(BuildContext context) => AuthPage(
    compact: true,
    showBackButton: false,
    child: Column(
      children: [
        const AuthIllustration(icon: Icons.check_rounded, scaleIn: true),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          liveRegion: true,
          child: const AuthHeading(
            title: 'Email verified!',
            description: 'Your FitNep account has been successfully verified.',
          ),
        ),
        if (recoveryAction != null) ...[
          const SizedBox(height: AppSpacing.lg),
          recoveryAction!,
        ],
      ],
    ),
  );
}
