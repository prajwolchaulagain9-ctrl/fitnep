import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/consultations/consultation.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/consultation_details_view.dart';
import '../../shared/top_back_button.dart';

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
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Consultations'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (_paymentJustVerified(journey)) ...[
                    const SuccessHero(
                      key: ValueKey('client_consultations_payment_verified'),
                      title: 'Payment verified',
                      message:
                          'Your package is active. Your care team will schedule '
                          'your consultation once your health intake has been '
                          'reviewed.',
                      icon: Icons.verified_rounded,
                    ),
                    const SizedBox(height: 16),
                  ],
                  ...consultations.when(
                    loading: () => const [
                      Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ],
                    error: (_, _) => [
                      FitCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Your consultations could not be loaded.',
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => ref.invalidate(provider),
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    data: (items) => _content(context, items),
                  ),
                ],
              ),
            ),
          ),
        ),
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
      return [
        FitCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const IconBadge(icon: Icons.event_note_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No consultations yet',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your care team will schedule a consultation after '
                      'reviewing your intake.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ];
    }

    return [
      SectionHeader(title: 'Upcoming'),
      const SizedBox(height: 8),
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
        for (final item in upcoming) _ConsultationTile(consultation: item),
      if (past.isNotEmpty) ...[
        const SizedBox(height: 20),
        SectionHeader(title: 'Past consultations'),
        const SizedBox(height: 8),
        for (final item in past) _ConsultationTile(consultation: item),
      ],
    ];
  }
}

class _ConsultationTile extends StatelessWidget {
  const _ConsultationTile({required this.consultation});

  final Consultation consultation;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.event_available_outlined, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Consultation',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ConsultationStatusChip(
                status: consultation.status,
                upcoming: consultation.isUpcoming,
              ),
            ],
          ),
          const SizedBox(height: 12),
          ConsultationDetailsView(consultation: consultation),
        ],
      ),
    ),
  );
}
