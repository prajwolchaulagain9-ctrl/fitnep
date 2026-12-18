import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/consultations/consultation.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import 'consultation_details_view.dart';
import '../../../repo/shared/friendly_error.dart';

/// Shows the next consultation for a client and, for the care team, lets the
/// assigned dietitian or an admin schedule, reschedule or cancel it.
class ConsultationCard extends ConsumerWidget {
  const ConsultationCard({
    required this.clientId,
    this.manage = false,
    this.assigned = false,
    this.compact = false,
    this.hideCompleted = false,
    super.key,
  });

  final String clientId;

  /// True for admin and dietitian viewers with `manage_consultations`.
  final bool manage;

  /// True when a staff member is viewing an assigned client, which reads the
  /// client-scoped endpoint instead of `/consultations/me`.
  final bool assigned;
  final bool compact;
  final bool hideCompleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = assigned
        ? clientConsultationsProvider(clientId)
        : ownConsultationsProvider(clientId);
    final consultations = ref.watch(provider);
    return consultations.when(
      // A client only sees this card once a consultation exists; the onboarding
      // panel already explains the missing step and keeps the home page compact.
      loading: () => manage
          ? const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          : const SizedBox.shrink(),
      error: (error, _) => manage
          ? _ErrorCard(error: error, onRetry: () => ref.invalidate(provider))
          : const SizedBox.shrink(),
      data: (items) {
        final visibleItems = hideCompleted
            ? items
                  .where((item) => item.status != ConsultationStatus.completed)
                  .toList()
            : items;
        if (!manage && visibleItems.isEmpty) return const SizedBox.shrink();
        return _Content(
          clientId: clientId,
          consultations: visibleItems,
          manage: manage,
          assigned: assigned,
          compact: compact,
        );
      },
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Consultations are unavailable.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(friendlyErrorMessage(error, action: 'load consultations')),
            const SizedBox(height: 8),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

class _Content extends ConsumerWidget {
  const _Content({
    required this.clientId,
    required this.consultations,
    required this.manage,
    required this.assigned,
    required this.compact,
  });

  final String clientId;
  final List<Consultation> consultations;
  final bool manage;
  final bool assigned;
  final bool compact;

  void _refresh(WidgetRef ref) {
    ref.invalidate(ownConsultationsProvider(clientId));
    ref.invalidate(clientConsultationsProvider(clientId));
    ref.invalidate(dietitianConsultationsProvider);
    ref.invalidate(clientOnboardingJourneyProvider(clientId));
    ref.invalidate(assignedOnboardingJourneyProvider(clientId));
  }

  Future<void> _save(
    WidgetRef ref,
    BuildContext context,
    Future<Consultation> Function() action,
  ) async {
    try {
      await action();
      _refresh(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Consultation saved.')));
      }
    } catch (failure) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyErrorMessage(failure, action: 'save the consultation'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _schedule(WidgetRef ref, BuildContext context) async {
    final submission = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _ConsultationEditor(),
    );
    if (submission == null || !context.mounted) return;
    await _save(
      ref,
      context,
      () => scheduleConsultation(ref, clientId, submission),
    );
  }

  Future<void> _reschedule(
    WidgetRef ref,
    BuildContext context,
    Consultation consultation,
  ) async {
    final submission = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ConsultationEditor(consultation: consultation),
    );
    if (submission == null || !context.mounted) return;
    await _save(
      ref,
      context,
      () => updateConsultation(ref, consultation.id, submission),
    );
  }

  Future<void> _complete(
    WidgetRef ref,
    BuildContext context,
    Consultation consultation,
  ) async {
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
    if (confirmed != true || !context.mounted) return;
    await _save(ref, context, () => completeConsultation(ref, consultation.id));
  }

  Future<void> _cancel(
    WidgetRef ref,
    BuildContext context,
    Consultation consultation,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel consultation?'),
        content: const Text(
          'The client will keep the session in their history marked as cancelled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel consultation'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await _save(
      ref,
      context,
      () => updateConsultation(ref, consultation.id, {'status': 'cancelled'}),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final upcoming = consultations.where((item) => item.isUpcoming).toList()
      ..sort((left, right) => left.scheduledAt.compareTo(right.scheduledAt));
    final next = upcoming.isEmpty ? null : upcoming.first;
    final latest = next ?? (consultations.isEmpty ? null : consultations.first);
    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 16 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Consultation',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
                if (latest != null)
                  ConsultationStatusChip(
                    status: latest.status,
                    upcoming: latest.isUpcoming,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (latest == null)
              Text(
                manage
                    ? 'No consultation is scheduled. Pick a time once the intake is ready.'
                    : 'Your care team will schedule a consultation after reviewing your intake.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              ConsultationDetailsView(consultation: latest),
            if (manage) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (latest == null || !latest.isUpcoming)
                    FilledButton.icon(
                      onPressed: () => _schedule(ref, context),
                      icon: const Icon(Icons.event_available_outlined),
                      label: Text(
                        latest == null
                            ? 'Schedule consultation'
                            : 'Schedule next consultation',
                      ),
                    ),
                  if (latest != null && latest.isUpcoming) ...[
                    OutlinedButton(
                      onPressed: () => _reschedule(ref, context, latest),
                      child: const Text('Reschedule'),
                    ),
                    TextButton(
                      onPressed: () => _cancel(ref, context, latest),
                      child: const Text('Cancel'),
                    ),
                  ],
                  if (latest != null &&
                      latest.status == ConsultationStatus.scheduled &&
                      latest.hasStarted)
                    TextButton(
                      onPressed: () => _complete(ref, context, latest),
                      child: const Text('Mark completed'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConsultationEditor extends StatefulWidget {
  const _ConsultationEditor({this.consultation});

  final Consultation? consultation;

  @override
  State<_ConsultationEditor> createState() => _ConsultationEditorState();
}

class _ConsultationEditorState extends State<_ConsultationEditor> {
  late DateTime _date;
  late TimeOfDay _time;
  late int _duration;
  late ConsultationMode _mode;
  final _location = TextEditingController();
  final _notes = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.consultation;
    // Picker fields always show Nepal time, so a device in another zone never
    // changes the appointment the care team is choosing.
    final initial =
        existing?.nepalScheduledAt ??
        nepalWallClock(DateTime.now())
            .add(const Duration(days: 1))
            .copyWith(
              hour: 10,
              minute: 0,
              second: 0,
              millisecond: 0,
              microsecond: 0,
            );
    _date = DateTime(initial.year, initial.month, initial.day);
    _time = TimeOfDay.fromDateTime(initial);
    _duration = existing?.durationMinutes ?? 30;
    _mode = existing?.mode ?? ConsultationMode.video;
    _location.text = existing?.location ?? '';
    _notes.text = existing?.notes ?? '';
  }

  @override
  void dispose() {
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// The picker's wall-clock fields are Nepal time; the API receives UTC.
  DateTime get _scheduledAt => nepalWallClockToUtc(
    DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute),
  );

  Future<void> _pickDate() async {
    final today = nepalWallClock(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year, today.month, today.day + 365),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  void _submit() {
    final scheduledAt = _scheduledAt;
    if (!scheduledAt.isAfter(DateTime.now())) {
      setState(() => _error = 'Choose a date and time in the future.');
      return;
    }
    if (_mode == ConsultationMode.inPerson && _location.text.trim().isEmpty) {
      setState(() => _error = 'Enter the in-person consultation location.');
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'scheduled_at': scheduledAt.toUtc().toIso8601String(),
      'duration_minutes': _duration,
      'mode': _mode.apiValue,
      'location': _location.text.trim(),
      'notes': _notes.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(
        widget.consultation == null
            ? 'Schedule consultation'
            : 'Reschedule consultation',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(localizations.formatMediumDate(_date)),
                  ),
                  OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.schedule_rounded),
                    label: Text(localizations.formatTimeOfDay(_time)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ConsultationMode>(
                initialValue: _mode,
                decoration: const InputDecoration(
                  labelText: 'Consultation type',
                ),
                items: [
                  for (final mode in ConsultationMode.values)
                    DropdownMenuItem(value: mode, child: Text(mode.label)),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _mode = value);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _duration,
                decoration: const InputDecoration(labelText: 'Length'),
                items: [
                  for (final minutes in [15, 30, 45, 60, 90])
                    DropdownMenuItem(
                      value: minutes,
                      child: Text('$minutes minutes'),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _duration = value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _location,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: _mode == ConsultationMode.inPerson
                      ? 'Location'
                      : 'Location or meeting link',
                ),
              ),
              TextField(
                controller: _notes,
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Notes for the client',
                ),
              ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(
            widget.consultation == null ? 'Schedule' : 'Save changes',
          ),
        ),
      ],
    );
  }
}
