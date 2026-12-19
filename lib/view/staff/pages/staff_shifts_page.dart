import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

/// The staff Shifts tab. FitNep has no shift or attendance data yet (no
/// collection, API or model), so every section says so instead of showing
/// invented hours or claiming that the staff member has no shifts. When the
/// backend provides shifts, replace the section bodies here.
class StaffShiftsPage extends StatelessWidget {
  const StaffShiftsPage({super.key});

  static const _sections = [
    (
      key: Key('staff_shifts_hours'),
      icon: Icons.schedule_rounded,
      title: 'Working hours',
      message: 'Your assigned working hours are not available yet.',
    ),
    (
      key: Key('staff_shifts_upcoming'),
      icon: Icons.event_available_outlined,
      title: 'Upcoming shifts',
      message: 'Your upcoming shifts are not available yet.',
    ),
    (
      key: Key('staff_shifts_history'),
      icon: Icons.history_rounded,
      title: 'Previous shifts and attendance',
      message: 'Your shift and attendance history is not available yet.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Shifts'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                GradientHeader(
                  borderRadius: BorderRadius.circular(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Shifts are not set up yet',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'FitNep does not record staff shifts or attendance '
                        'yet. This page does not tell you whether you are '
                        'scheduled to work.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: muted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                for (final section in _sections) ...[
                  const SizedBox(height: 24),
                  SectionHeader(title: section.title),
                  const SizedBox(height: 12),
                  FitCard(
                    key: section.key,
                    child: Row(
                      children: [
                        IconBadge(icon: section.icon, tone: FitTone.neutral),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            section.message,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
