import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../model/consultations/consultation.dart';

/// The shared consultation summary used by the client/staff card and by the
/// consultation details page reached from a notification.
class ConsultationDetailsView extends StatelessWidget {
  const ConsultationDetailsView({required this.consultation, super.key});

  final Consultation consultation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final nepal = consultation.nepalScheduledAt;
    final date = localizations.formatFullDate(nepal);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(nepal));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DetailLine(
          icon: Icons.schedule_rounded,
          text: '$date at $time · ${consultation.durationMinutes} min NPT',
          emphasized: true,
        ),
        _DetailLine(icon: _modeIcon, text: consultation.mode.label),
        if (consultation.dietitianName case final name?)
          _DetailLine(icon: Icons.person_outline_rounded, text: name),
        if (consultation.meetingLink case final link?)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.link_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    link,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Copy meeting link',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(content: Text('Meeting link copied.')),
                        );
                    }
                  },
                ),
              ],
            ),
          )
        else if (consultation.mode != ConsultationMode.inPerson)
          _DetailLine(
            icon: Icons.link_off_rounded,
            text: 'Meeting link not shared yet',
          ),
        if (consultation.place case final place?)
          _DetailLine(icon: Icons.place_outlined, text: place),
        if (consultation.notes case final notes?)
          _DetailLine(icon: Icons.notes_rounded, text: notes),
      ],
    );
  }

  IconData get _modeIcon => switch (consultation.mode) {
    ConsultationMode.video => Icons.videocam_outlined,
    ConsultationMode.phone => Icons.call_outlined,
    ConsultationMode.inPerson => Icons.place_outlined,
  };
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({
    required this.icon,
    required this.text,
    this.emphasized = false,
  });

  final IconData icon;
  final String text;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: emphasized ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ConsultationStatusChip extends StatelessWidget {
  const ConsultationStatusChip({
    required this.status,
    required this.upcoming,
    super.key,
  });

  final ConsultationStatus status;
  final bool upcoming;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = upcoming ? 'Upcoming' : status.label;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: status == ConsultationStatus.cancelled
            ? colors.surfaceContainerHighest
            : colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: status == ConsultationStatus.cancelled
                ? colors.onSurfaceVariant
                : colors.onPrimaryContainer,
            letterSpacing: 0,
          ),
        ),
      ),
    );
  }
}
