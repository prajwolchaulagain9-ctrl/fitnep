import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../consultations/consultation.dart';
import '../../onboarding/onboarding_journey.dart';
import '../../consultations/consultation_controller.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../consultations/widgets/consultation_details_view.dart';
import '../../onboarding/client_onboarding_providers.dart';

/// The client's consultations: upcoming first, then past ones. Consultations
/// are scheduled by the care team, so the client cannot book here.
class ClientConsultationsPage extends ConsumerWidget {
  const ClientConsultationsPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = ownConsultationsProvider(clientId);
    final consultations = ref.watch(provider);
    final journey = ref.watch(clientOnboardingJourneyProvider(clientId)).value;

    Future<void> refresh() async {
      ref.invalidate(clientOnboardingJourneyProvider(clientId));
      ref.invalidate(provider);
      await ref.read(provider.future).catchError((_) => <Consultation>[]);
    }

    return Scaffold(
      appBar: const FitAppBar(title: 'Consultations'),
      body: FitPageList(
        onRefresh: refresh,
        children: [
          if (_paymentJustVerified(journey)) ...[
            const SuccessHero(
              key: ValueKey('client_consultations_payment_verified'),
              title: 'Payment verified',
              message:
                  'Your package is active. Your care team will schedule your '
                  'consultation once your health intake has been reviewed.',
              icon: Icons.verified_rounded,
            ),
            const SizedBox(height: AppSpacing.section),
          ],
          ...consultations.when(
            loading: () => const [FitLoadingState()],
            error: (_, _) => [
              FitErrorState(
                title: 'Consultations unavailable',
                message: 'Your consultations could not be loaded.',
                onRetry: () => ref.invalidate(provider),
              ),
            ],
            data: (items) => _content(context, items),
          ),
        ],
      ),
    );
  }

  bool _paymentJustVerified(ClientOnboardingJourney? journey) {
    if (journey == null) return false;
    OnboardingStepState? state(String key) {
      for (final step in journey.steps) {
        if (step.key == key) return step.state;
      }
      return null;
    }

    return state('payment') == OnboardingStepState.completed &&
        state('consultation') != OnboardingStepState.completed;
  }

  List<Widget> _content(BuildContext context, List<Consultation> items) {
    final upcoming = items.where((item) => item.isUpcoming).toList()
      ..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
    final past = items.where((item) => !item.isUpcoming).toList()
      ..sort((a, b) => b.scheduledAt.compareTo(a.scheduledAt));
    final theme = Theme.of(context);

    if (items.isEmpty) {
      return const [
        FitEmptyState(
          icon: Icons.event_note_outlined,
          title: 'No consultations yet',
          message:
              'Your care team will schedule a consultation after reviewing '
              'your intake.',
        ),
      ];
    }

    return [
      const SectionHeader(title: 'Upcoming'),
      const SizedBox(height: AppSpacing.md),
      if (upcoming.isEmpty)
        FitCard(
          child: Text(
            'No upcoming consultation. Your dietitian will schedule the next '
            'one when it is needed.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        )
      else
        _tiles(upcoming),
      if (past.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Past consultations'),
        const SizedBox(height: AppSpacing.md),
        _tiles(past),
      ],
    ];
  }

  Widget _tiles(List<Consultation> items) => FitCardColumn(
    children: [
      for (final item in items)
        ConsultationTile(consultation: item, title: 'Consultation'),
    ],
  );
}
