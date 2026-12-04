import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/consultations/consultation.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../widgets/consultation_details_view.dart';

/// Every consultation for the clients currently assigned to the dietitian,
/// grouped by upcoming, completed and cancelled. The backend scopes the list to
/// the active assignment, so a previous or unassigned dietitian sees nothing.
class DietitianConsultationAgendaPage extends ConsumerWidget {
  const DietitianConsultationAgendaPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = dietitianConsultationsProvider;
    final state = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: const Text('Consultation agenda')),
      body: SafeArea(
        top: false,
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => _AgendaError(
            error: error,
            onRetry: () => ref.invalidate(provider),
          ),
          data: (consultations) => RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(provider);
              await ref.read(provider.future);
            },
            child: _AgendaList(
              consultations: consultations,
              onCompleted: (consultation) =>
                  _refreshAfterCompletion(ref, consultation),
            ),
          ),
        ),
      ),
    );
  }

  void _refreshAfterCompletion(WidgetRef ref, Consultation consultation) {
    ref.invalidate(dietitianConsultationsProvider);
    ref.invalidate(assignedOnboardingJourneyProvider(consultation.clientId));
    ref.invalidate(clientOnboardingJourneyProvider(consultation.clientId));
  }
}

class _AgendaList extends StatelessWidget {
  const _AgendaList({required this.consultations, required this.onCompleted});

  final List<Consultation> consultations;
  final ValueChanged<Consultation> onCompleted;

  @override
  Widget build(BuildContext context) {
    if (consultations.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: const [
          Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No consultations yet. Appointments for your assigned clients will appear here.',
              ),
            ),
          ),
        ],
      );
    }
    final upcoming =
        consultations
            .where((item) => item.status == ConsultationStatus.scheduled)
            .toList()
          ..sort(
            (left, right) => left.scheduledAt.compareTo(right.scheduledAt),
          );
    final completed = _descending(
      consultations.where(
        (item) => item.status == ConsultationStatus.completed,
      ),
    );
    final cancelled = _descending(
      consultations.where(
        (item) => item.status == ConsultationStatus.cancelled,
      ),
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (final section in [
          ('Upcoming', upcoming),
          ('Completed', completed),
          ('Cancelled', cancelled),
        ])
          if (section.$2.isNotEmpty) ...[
            _SectionHeader(label: section.$1, count: section.$2.length),
            for (final consultation in section.$2)
              _AgendaCard(consultation: consultation, onCompleted: onCompleted),
          ],
      ],
    );
  }

  static List<Consultation> _descending(Iterable<Consultation> items) =>
      items.toList()
        ..sort((left, right) => right.scheduledAt.compareTo(left.scheduledAt));
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          '$label ($count)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    );
  }
}

class _AgendaCard extends ConsumerStatefulWidget {
  const _AgendaCard({required this.consultation, required this.onCompleted});

  final Consultation consultation;
  final ValueChanged<Consultation> onCompleted;

  @override
  ConsumerState<_AgendaCard> createState() => _AgendaCardState();
}

class _AgendaCardState extends ConsumerState<_AgendaCard> {
  bool _saving = false;

  Future<void> _complete() async {
    final consultation = widget.consultation;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark consultation completed?'),
        content: const Text(
          'The appointment will be closed as completed and cannot be cancelled afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep it scheduled'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Mark completed'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await completeConsultation(ref, consultation.id);
      if (!mounted) return;
      widget.onCompleted(consultation);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Consultation marked completed.')),
        );
    } catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failure.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final consultation = widget.consultation;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    consultation.clientName ?? 'Client',
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ConsultationStatusChip(
                  status: consultation.status,
                  upcoming: consultation.isUpcoming,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ConsultationDetailsView(consultation: consultation),
            if (consultation.status == ConsultationStatus.scheduled &&
                consultation.hasStarted) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _saving ? null : _complete,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.task_alt_rounded, size: 18),
                  label: const Text('Mark completed'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AgendaError extends StatelessWidget {
  const _AgendaError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.event_busy_rounded,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 18),
            Text(
              'Agenda unavailable',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 10),
            Text(
              error.toString(),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
