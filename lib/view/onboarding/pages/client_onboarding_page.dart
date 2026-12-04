import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../viewmodel/onboarding/client_onboarding_controller.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../../widgets/app_page.dart';
import '../../health_assessment/widgets/client_details_form.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_enrollment_overview.dart';

class ClientOnboardingPage extends ConsumerStatefulWidget {
  const ClientOnboardingPage({super.key, required this.clientId});

  final String clientId;

  @override
  ConsumerState<ClientOnboardingPage> createState() =>
      _ClientOnboardingPageState();
}

class _ClientOnboardingPageState extends ConsumerState<ClientOnboardingPage> {
  bool? _showIntake;

  @override
  Widget build(BuildContext context) {
    final clientId = widget.clientId;
    final progress = clientOnboardingProgressProvider(clientId);
    final submission = clientOnboardingControllerProvider(clientId);
    final saving = ref.watch(submission);
    final saveError = switch (saving.error) {
      AuthorizationFailure(:final message) => message,
      null => null,
      _ => 'Could not finish setup. Please try again.',
    };
    return ref
        .watch(progress)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const AppPage(
            title: 'Set up FitNEP',
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => AppPage(
            title: 'Set up FitNEP',
            child: Column(
              children: [
                Text(
                  error is AuthorizationFailure
                      ? error.message
                      : 'Could not open your setup. Please try again.',
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => ref.invalidate(progress),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
          data: (saved) {
            final needsSetup = saved.status == ClientOnboardingStatus.pending;

            Future<void> finish({
              required bool skipped,
              double? heightCm,
              double? weightKg,
            }) async {
              final status = skipped
                  ? ClientOnboardingStatus.skipped
                  : ClientOnboardingStatus.completed;
              if (saved.status.index < status.index) {
                final result = await ref
                    .read(submission.notifier)
                    .save(
                      status: status,
                      heightCm: heightCm,
                      weightKg: weightKg,
                    );
                if (result == null || !context.mounted) return;
              }
              if (!context.mounted) return;
              final router = GoRouter.of(context);
              ref.invalidate(progress);
              if (needsSetup && !skipped) {
                setState(() => _showIntake = false);
              } else if (!needsSetup && router.canPop()) {
                router.pop();
              } else {
                router.go(AppRoutes.clientHome);
              }
            }

            if (_showIntake ?? !needsSetup) {
              return ClientDetailsForm(
                key: ValueKey(clientId),
                clientId: clientId,
                finishingJourney: saving.isLoading,
                journeyError: saveError,
                onFinishJourney: finish,
                onBackToOverview: needsSetup
                    ? () => setState(() => _showIntake = false)
                    : null,
              );
            }

            return ClientEnrollmentOverview(
              intakeComplete: saved.status == ClientOnboardingStatus.completed,
              onOpenIntake: () {
                ref.read(submission.notifier).clearError();
                setState(() => _showIntake = true);
              },
              onDashboard: () => finish(skipped: true),
              saving: saving.isLoading,
              error: saveError,
            );
          },
        );
  }
}
