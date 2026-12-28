import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../repo/authentication/authentication_service.dart';
import '../../../repo/authentication/email_verification_service.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../sign_out_to_welcome.dart';
import '../widgets/auth_page.dart';
import '../widgets/verification_code_field.dart';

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
  bool _busy = false;
  bool _sent = false;
  bool _usingLink = false;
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
    if (_busy || (!useLink && _remaining > 0)) return;
    setState(() {
      _busy = true;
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
        _startCooldown(delivery.resendAfterSeconds);
      });
    } on EmailVerificationFailure catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          if (error.retryAfterSeconds case final int seconds) {
            _startCooldown(seconds);
          }
        });
      }
    } on AuthenticationFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'We couldn\u2019t send your code. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_busy || ref.read(authenticationControllerProvider).isLoading) return;
    if (!_usingLink && _code.text.length != VerificationCodeField.length) {
      setState(() => _invalidCode = true);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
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
      _code.clear();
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
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _continueAfterVerification() async {
    final router = GoRouter.of(context);
    if (await ref
        .read(emailVerificationRefreshProvider.notifier)
        .refreshAfterConfirmation()) {
      router.go(AppRoutes.dashboard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(authenticationStateProvider).value?.email;
    final action = ref.watch(authenticationControllerProvider);
    final busy = _busy || action.isLoading;
    final error = _error ?? action.errorMessage;
    final theme = Theme.of(context);
    final deliveryType = _usingLink ? 'link' : 'code';
    return AuthPage(
      compact: true,
      showBackButton: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _VerificationIllustration(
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
          if (_invalidCode &&
              _code.text.length != VerificationCodeField.length) ...[
            const Align(
              alignment: Alignment.center,
              child: FitErrorText('Enter the 6-digit code from your email.'),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (error != null) ...[
            Align(alignment: Alignment.center, child: FitErrorText(error)),
            const SizedBox(height: AppSpacing.md),
          ],
          FilledButton(
            onPressed: busy ? null : _verify,
            child: Text(
              _busy
                  ? 'Please wait\u2026'
                  : _usingLink
                  ? 'I verified my email'
                  : 'Verify email',
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          if (_sent)
            Text(
              "Didn't receive the $deliveryType?",
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          Center(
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
                      ),
                    ),
                  )
                : TextButton(
                    onPressed: busy ? null : () => _send(resend: _sent),
                    child: Text(
                      _sent
                          ? 'Resend $deliveryType'
                          : 'Send verification email',
                      textAlign: TextAlign.center,
                    ),
                  ),
          ),
          if (!_usingLink && _error != null && _remaining == 0)
            Center(
              child: TextButton(
                onPressed: busy ? null : () => _send(useLink: true),
                child: const Text(
                  'Send a verification link instead',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpacing.xs,
            children: [
              TextButton(
                onPressed: () => context.pushNamed(AppRoutes.privacyPolicy),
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
        const _VerificationIllustration(
          icon: Icons.check_rounded,
          scaleIn: true,
        ),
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

class _VerificationIllustration extends StatelessWidget {
  const _VerificationIllustration({required this.icon, this.scaleIn = false});

  final IconData icon;
  final bool scaleIn;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: reduceMotion
            ? Duration.zero
            : scaleIn
            ? const Duration(milliseconds: 480)
            : AppMotion.medium,
        curve: Curves.easeOutCubic,
        builder: (context, progress, child) => Opacity(
          opacity: progress,
          child: Transform.scale(
            scale: scaleIn ? .75 + .25 * progress : 1,
            child: child,
          ),
        ),
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primary.withValues(alpha: .07),
            border: Border.all(color: colors.primary.withValues(alpha: .15)),
          ),
          child: Icon(icon, size: 25, color: colors.primary),
        ),
      ),
    );
  }
}
