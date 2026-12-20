import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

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
      appBar: const FitAppBar(title: 'Shifts'),
      body: FitPageList(
        children: [
          GradientHeader(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                Text(
                  'Shifts are not set up yet',
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  'FitNep does not record staff shifts or attendance yet. '
                  'This page does not tell you whether you are scheduled to '
                  'work.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ],
            ),
          ),
          for (final section in _sections) ...[
            const SizedBox(height: AppSpacing.section),
            SectionHeader(title: section.title),
            const SizedBox(height: AppSpacing.md),
            FitCard(
              key: section.key,
              child: Row(
                spacing: AppSpacing.md,
                children: [
                  IconBadge(icon: section.icon, tone: FitTone.neutral),
                  Expanded(
                    child: Text(
                      section.message,
                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
