import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../model/dietitians/dietitian_profile.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/top_back_button.dart';
import '../widgets/dietitian_photo.dart';

/// Public "Our dietitians" page: a short card for each dietitian, which
/// leads to their full profile.
class DietitiansPage extends StatelessWidget {
  const DietitiansPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppPage(
      alignment: Alignment.topCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PublicPageBackButton(),
          ),
          const SizedBox(height: AppSpacing.sm),
          GradientHeader(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Our dietitians',
                    style:
                        (_hasLargeText(context)
                                ? theme.textTheme.headlineSmall
                                : theme.textTheme.headlineMedium)
                            ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Meet the FitNep nutrition team. Your dietitian is assigned '
                  'after your package payment is verified.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final dietitian in fitnepDietitians) ...[
            _DietitianCard(
              key: Key('dietitian_card_${dietitian.id}'),
              dietitian: dietitian,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
        ],
      ),
    );
  }
}

/// With large text the photo sits above the name and the title is a step
/// smaller; otherwise words would break in the middle on a small phone.
bool _hasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.3;

class _DietitianCard extends StatelessWidget {
  const _DietitianCard({required this.dietitian, super.key});

  final DietitianProfile dietitian;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photo = DietitianPhotoView(
      dietitian: dietitian,
      size: DietitianPhotoView.cardSize,
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xxs,
      children: [
        Text(dietitian.name, style: theme.textTheme.titleMedium),
        Text(
          dietitian.designation,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasLargeText(context)) ...[
            Align(alignment: AlignmentDirectional.centerStart, child: photo),
            const SizedBox(height: AppSpacing.md),
            heading,
          ] else
            Row(
              spacing: AppSpacing.lg,
              children: [
                photo,
                Expanded(child: heading),
              ],
            ),
          const SizedBox(height: AppSpacing.md),
          if (dietitian.currentRole case final role?)
            _Fact(icon: Icons.work_outline_rounded, text: role),
          _Fact(
            icon: Icons.school_outlined,
            text: dietitian.highestQualification,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            dietitian.introduction,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          OutlinedButton(
            key: Key('dietitian_view_profile_${dietitian.id}'),
            onPressed: () => context.pushNamed(
              AppRoutes.dietitianProfile,
              pathParameters: {'id': dietitian.id},
            ),
            child: Text(
              'View Profile',
              semanticsLabel: 'View profile of ${dietitian.name}',
            ),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.sm,
        children: [
          Icon(
            icon,
            size: AppSizes.iconSmall,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
