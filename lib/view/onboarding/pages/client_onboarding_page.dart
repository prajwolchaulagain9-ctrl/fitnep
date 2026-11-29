import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../shared/widgets/app_page.dart';
import '../../../model/authorization/account.dart';
import '../../health_assessment/widgets/client_details_form.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../viewmodel/onboarding/client_onboarding_controller.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';

class ClientOnboardingPage extends ConsumerWidget {
  const ClientOnboardingPage({super.key, required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = clientOnboardingProgressProvider(clientId);
    final submission = clientOnboardingControllerProvider(clientId);
    final saving = ref.watch(submission);
    return ref
        .watch(progress)
        .when(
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
          data: (saved) => ClientDetailsForm(
            key: ValueKey(clientId),
            clientId: clientId,
            finishingJourney: saving.isLoading,
            journeyError: switch (saving.error) {
              AuthorizationFailure(:final message) => message,
              null => null,
              _ => 'Could not finish setup. Please try again.',
            },
            onFinishJourney: ({required skipped, heightCm, weightKg}) async {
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
              if (saved.status == ClientOnboardingStatus.pending) {
                router.goNamed(
                  AppRoutes.clientPackagesName,
                  extra: AppRoutes.packagesFromInitialOnboarding,
                );
              } else if (router.canPop()) {
                router.pop();
              } else {
                router.go(AppRoutes.clientHome);
              }
            },
          ),
        );
  }
}
