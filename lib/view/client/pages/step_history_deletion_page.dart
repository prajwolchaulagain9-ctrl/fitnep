import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/step_history.dart';
import '../../../repo/authentication/step_history_deletion_service.dart';
import '../../../repo/client/health_connection_store.dart';
import '../../../repo/client/step_history_repository.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../viewmodel/client/step_history.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// Permanently deletes the signed-in client's saved daily steps. Opened from
/// Step history, and from the privacy step by a client who has not accepted
/// the current policy.
///
/// Deleting takes a tick and a separate button, and success shows only after
/// the server confirmed it.
class StepHistoryDeletionPage extends ConsumerStatefulWidget {
  const StepHistoryDeletionPage({
    required this.clientId,
    this.withoutPolicy = false,
    super.key,
  });

  /// The signed-in client, never someone else.
  final String clientId;

  /// Uses the deletion-only session instead of the normal one, which needs the
  /// current privacy policy.
  final bool withoutPolicy;

  static const understoodKey = Key('step_history_delete_understood');
  static const deleteKey = Key('step_history_delete_confirm');
  static const signInKey = Key('step_history_delete_sign_in');
  static const doneKey = Key('step_history_delete_done');

  static Future<void> open(
    BuildContext context, {
    required String clientId,
    bool withoutPolicy = false,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => StepHistoryDeletionPage(
        clientId: clientId,
        withoutPolicy: withoutPolicy,
      ),
    ),
  );

  @override
  ConsumerState<StepHistoryDeletionPage> createState() =>
      _StepHistoryDeletionPageState();
}

class _StepHistoryDeletionPageState
    extends ConsumerState<StepHistoryDeletionPage> {
  bool _understood = false;
  bool _busy = false;
  bool _deleted = false;
  StepHistoryDeletionProblem? _problem;

  Future<void> _delete() async {
    if (_busy || !_understood) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    StepHistoryDeletionProblem? problem;
    try {
      await (widget.withoutPolicy
          ? ref
                .read(stepHistoryDeletionServiceProvider)
                .deleteOwnHistory(widget.clientId)
          : ref.read(stepHistoryRepositoryProvider).deleteAll(widget.clientId));
    } on StepHistoryDeletionFailure catch (failure) {
      problem = failure.problem;
    } catch (_) {
      problem = StepHistoryDeletionProblem.unconfirmed;
    }
    if (!mounted) return;
    // Also after a lost answer: the days may be gone.
    unawaited(
      ref
          .read(healthConnectionStoreProvider)
          .forgetSent(widget.clientId)
          .catchError((Object _) {}),
    );
    ref.invalidate(stepHistoryProvider);
    setState(() {
      _busy = false;
      _problem = problem;
      _deleted = problem == null;
    });
  }

  Future<void> _signInAgain() async {
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (await ref.read(authenticationControllerProvider.notifier).signOut()) {
      router.go(AppRoutes.loginPath);
    } else {
      messenger.showMessage(
        'Could not sign out. Please try again.',
        tone: FitTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: const FitAppBar(title: 'Delete step history'),
      body: FitPageScroll(
        maxWidth: AppLayout.formWidth,
        children: _deleted ? _result(context) : _form(context),
      ),
    ),
  );

  List<Widget> _result(BuildContext context) => [
    const FitNotice(
      tone: FitTone.success,
      liveRegion: true,
      title: 'Your step history is deleted',
      message:
          'FitNep confirmed it. Your daily step goal and your other records '
          'were not changed.',
    ),
    if (widget.withoutPolicy) ...[
      const SizedBox(height: AppSpacing.md),
      const Text('You have not accepted the Privacy Policy.'),
    ],
    const SizedBox(height: AppSpacing.lg),
    FilledButton(
      key: StepHistoryDeletionPage.doneKey,
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Done'),
    ),
  ];

  List<Widget> _form(BuildContext context) {
    final signingOut = ref.watch(
      authenticationControllerProvider.select((action) => action.isLoading),
    );
    return [
      Text(
        'Delete all your saved daily steps?',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: AppSpacing.lg),
      const FitNotice(
        tone: FitTone.danger,
        title: 'Deleted for good',
        message:
            'Every daily step total FitNep has saved for you. This cannot be '
            'undone, and a phone cannot send the days before today again.',
      ),
      const SizedBox(height: AppSpacing.md),
      const FitNotice(
        tone: FitTone.neutral,
        title: 'Not deleted',
        message:
            'Your daily step goal, older activity records that were saved '
            'without a date, and everything else in your account.',
      ),
      if (!widget.withoutPolicy) ...[
        const SizedBox(height: AppSpacing.md),
        const Text(
          'While Health Connect is connected, FitNep starts a new history from '
          'today. To stop that, disconnect it on the Health Data page first.',
        ),
      ],
      if (widget.withoutPolicy) ...[
        const SizedBox(height: AppSpacing.md),
        const Text(
          'You can do this without accepting the Privacy Policy. If you signed '
          'in a while ago, FitNep asks you to sign in again first.',
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      CheckboxListTile(
        key: StepHistoryDeletionPage.understoodKey,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('I understand that this cannot be undone'),
        value: _understood,
        onChanged: _busy
            ? null
            : (value) => setState(() => _understood = value == true),
      ),
      if (_problem case final problem?) ...[
        const SizedBox(height: AppSpacing.sm),
        FitNotice(
          tone: FitTone.warning,
          liveRegion: true,
          title: switch (problem) {
            StepHistoryDeletionProblem.signInAgain => 'Sign in again first',
            StepHistoryDeletionProblem.refused => 'Not possible right now',
            StepHistoryDeletionProblem.unconfirmed => 'Not confirmed',
          },
          message: switch (problem) {
            StepHistoryDeletionProblem.signInAgain =>
              widget.withoutPolicy
                  ? 'FitNep has not confirmed the deletion. Sign in again, then '
                        'choose Delete my stored step history once more.'
                  : 'FitNep has not confirmed the deletion. Sign in again, then '
                        'delete your step history once more.',
            StepHistoryDeletionProblem.refused =>
              'FitNep did not allow this for your account. Open FitNep again, '
                  'or contact FitNep support.',
            StepHistoryDeletionProblem.unconfirmed =>
              'FitNep could not confirm the deletion, so your step history may '
                  'still be there. It is safe to try again.',
          },
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      if (_problem == StepHistoryDeletionProblem.signInAgain)
        FilledButton(
          key: StepHistoryDeletionPage.signInKey,
          onPressed: signingOut ? null : () => unawaited(_signInAgain()),
          child: signingOut ? const FitSpinner() : const Text('Sign in again'),
        )
      else
        FilledButton(
          key: StepHistoryDeletionPage.deleteKey,
          style: destructiveButtonStyle(context),
          onPressed: _understood && !_busy ? () => unawaited(_delete()) : null,
          child: _busy
              ? const FitSpinner()
              : Text(_problem == null ? 'Delete permanently' : 'Try again'),
        ),
      const SizedBox(height: AppSpacing.sm),
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Keep my step history'),
      ),
    ];
  }
}
