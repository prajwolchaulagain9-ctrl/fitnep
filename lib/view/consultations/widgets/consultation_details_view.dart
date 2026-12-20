import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../model/consultations/consultation.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';

/// One consultation as a card: who or what it is, its status and its
/// details. The same card is used in the client's list, the dietitian's
/// agenda and on the details page.
class ConsultationTile extends StatelessWidget {
  const ConsultationTile({
    required this.consultation,
    required this.title,
    this.action,
    super.key,
  });

  final Consultation consultation;

  /// The client's name in the agenda, otherwise "Consultation".
  final String title;

  /// Below the details, for example "Mark completed".
  final Widget? action;

  @override
  Widget build(BuildContext context) => FitCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.md,
      children: [
        Row(
          spacing: AppSpacing.md,
          children: [
            IconBadge(
              icon: Icons.event_note_outlined,
              size: AppSizes.badgeSmall,
              tone: consultationStatusTone(consultation.status),
            ),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xxs,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  ConsultationStatusChip(
                    status: consultation.status,
                    upcoming: consultation.isUpcoming,
                  ),
                ],
              ),
            ),
          ],
        ),
        ConsultationDetailsView(consultation: consultation),
        if (action case final action?)
          Align(alignment: AlignmentDirectional.centerEnd, child: action),
      ],
    ),
  );
}

/// When, how and with whom a consultation takes place.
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
                  size: AppSizes.iconSmall,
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
                  icon: const Icon(
                    Icons.copy_rounded,
                    size: AppSizes.iconSmall,
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showMessage(
                        'Meeting link copied.',
                        tone: FitTone.success,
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
          Icon(
            icon,
            size: AppSizes.iconSmall,
            color: theme.colorScheme.onSurfaceVariant,
          ),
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
  Widget build(BuildContext context) => StatusChip(
    label: upcoming ? 'Upcoming' : status.label,
    tone: consultationStatusTone(status),
  );
}
