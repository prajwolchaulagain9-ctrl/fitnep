import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../model/dietitians/dietitian_profile.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/dietitian_photo.dart';

/// One dietitian's public profile, opened from "Our dietitians".
class DietitianProfilePage extends StatelessWidget {
  const DietitianProfilePage({required this.dietitianId, super.key});

  final String? dietitianId;

  @override
  Widget build(BuildContext context) {
    final dietitian = dietitianProfileById(dietitianId);
    return Scaffold(
      appBar: const FitAppBar(title: 'Dietitian profile'),
      body: dietitian == null
          ? FitEmptyState(
              icon: Icons.person_search_outlined,
              title: 'Profile not found',
              message: 'This dietitian profile is not available.',
              action: OutlinedButton(
                onPressed: () => context.goNamed(AppRoutes.dietitians),
                child: const Text('See our dietitians'),
              ),
            )
          : FitPageScroll(
              children: [
                _ProfileHeader(dietitian: dietitian),
                const SizedBox(height: AppSpacing.section),
                FitSection(
                  title: 'About',
                  children: [
                    Text(
                      dietitian.biography,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.section),
                _EntrySection(
                  title: 'Areas of expertise',
                  icon: Icons.check_circle_outline_rounded,
                  entries: [
                    for (final area in dietitian.expertise)
                      DietitianProfileEntry(title: area),
                  ],
                ),
                const SizedBox(height: AppSpacing.section),
                _EntrySection(
                  title: 'Academic qualifications',
                  icon: Icons.school_outlined,
                  entries: dietitian.qualifications,
                ),
                const SizedBox(height: AppSpacing.section),
                _EntrySection(
                  title: 'Professional experience',
                  icon: Icons.work_outline_rounded,
                  entries: dietitian.experience,
                ),
                if (dietitian.training.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.section),
                  _EntrySection(
                    title: 'Training and achievements',
                    icon: Icons.workspace_premium_outlined,
                    entries: dietitian.training,
                  ),
                ],
              ],
            ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.dietitian});

  final DietitianProfile dietitian;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GradientHeader(
      child: Column(
        children: [
          DietitianPhotoView(
            dietitian: dietitian,
            size: DietitianPhotoView.profileSize,
          ),
          const SizedBox(height: AppSpacing.lg),
          Semantics(
            header: true,
            child: Text(
              dietitian.name,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            dietitian.designation,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          if (dietitian.currentRole case final role?) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              role,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EntrySection extends StatelessWidget {
  const _EntrySection({
    required this.title,
    required this.icon,
    required this.entries,
  });

  final String title;
  final IconData icon;
  final List<DietitianProfileEntry> entries;

  @override
  Widget build(BuildContext context) => FitSection(
    title: title,
    children: [
      for (final (index, entry) in entries.indexed) ...[
        if (index > 0) const SizedBox(height: AppSpacing.lg),
        _EntryRow(icon: icon, entry: entry),
      ],
    ],
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.icon, required this.entry});

  final IconData icon;
  final DietitianProfileEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.md,
      children: [
        Icon(icon, size: AppSizes.icon, color: theme.colorScheme.primary),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.hairline,
            children: [
              Text(
                entry.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (entry.organisation case final organisation?)
                Text(organisation, style: muted),
              if (entry.period case final period?)
                Text(period, style: theme.textTheme.bodySmall),
              if (entry.detail case final detail?) Text(detail, style: muted),
            ],
          ),
        ),
      ],
    );
  }
}
