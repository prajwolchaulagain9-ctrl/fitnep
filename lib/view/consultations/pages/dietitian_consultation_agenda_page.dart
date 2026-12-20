import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/consultations/consultation.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/consultation_details_view.dart';
import '../../../repo/shared/friendly_error.dart';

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
      appBar: const FitAppBar(title: 'Consultation agenda'),
      body: state.when(
        loading: () => const FitLoadingState(),
        error: (error, _) => FitErrorState(
          icon: Icons.event_busy_rounded,
          title: 'Agenda unavailable',
          message: friendlyErrorMessage(error, action: 'load your agenda'),
          onRetry: () => ref.invalidate(provider),
        ),
        data: (consultations) => _AgendaList(
          consultations: consultations,
          onRefresh: () async {
            ref.invalidate(provider);
            await ref.read(provider.future);
          },
          onCompleted: (consultation) =>
              _refreshAfterCompletion(ref, consultation),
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
  const _AgendaList({
    required this.consultations,
    required this.onRefresh,
    required this.onCompleted,
  });

  final List<Consultation> consultations;
  final RefreshCallback onRefresh;
  final ValueChanged<Consultation> onCompleted;

  @override
  Widget build(BuildContext context) {
    if (consultations.isEmpty) {
      return FitPageList(
        onRefresh: onRefresh,
        children: const [
          FitEmptyState(
            icon: Icons.event_available_outlined,
            title: 'No consultations yet',
            message: 'Appointments for your assigned clients will appear here.',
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
    final sections = [
      ('Upcoming', upcoming),
      ('Completed', completed),
      ('Cancelled', cancelled),
    ].where((section) => section.$2.isNotEmpty).toList();
    return FitPageList(
      onRefresh: onRefresh,
      children: [
        for (final (index, (label, items)) in sections.indexed) ...[
          if (index > 0) const SizedBox(height: AppSpacing.section),
          SectionHeader(title: '$label (${items.length})'),
          for (final consultation in items)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: _AgendaCard(
                consultation: consultation,
                onCompleted: onCompleted,
              ),
            ),
        ],
      ],
    );
  }

  static List<Consultation> _descending(Iterable<Consultation> items) =>
      items.toList()
        ..sort((left, right) => right.scheduledAt.compareTo(left.scheduledAt));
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
    var notes = consultation.notes ?? '';
    final confirmed = await confirmAction(
      context,
      title: 'Mark consultation completed?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          const Text(
            'The appointment will be closed as completed and cannot be '
            'cancelled afterwards.',
          ),
          TextFormField(
            initialValue: notes,
            onChanged: (value) => notes = value,
            decoration: const InputDecoration(
              labelText: 'Notes and outcomes',
              hintText: 'Record notes and outcomes from this consultation',
            ),
            minLines: 3,
            maxLines: 3,
            maxLength: 1000,
          ),
        ],
      ),
      cancelLabel: 'Keep it scheduled',
      confirmLabel: 'Mark completed',
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    try {
      await completeConsultation(ref, consultation.id, notes: notes.trim());
      if (!mounted) return;
      widget.onCompleted(consultation);
      ScaffoldMessenger.of(context)
          .showMessage('Consultation marked completed.', tone: FitTone.success);
    } catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(failure, action: 'update the consultation'),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final consultation = widget.consultation;
    return ConsultationTile(
      consultation: consultation,
      title: consultation.clientName ?? 'Client',
      action:
          consultation.status == ConsultationStatus.scheduled &&
              consultation.hasStarted
          ? TextButton.icon(
              onPressed: _saving ? null : _complete,
              icon: _saving
                  ? const FitSpinner()
                  : const Icon(Icons.task_alt_rounded),
              label: const Text('Mark completed'),
            )
          : null,
    );
  }
}
