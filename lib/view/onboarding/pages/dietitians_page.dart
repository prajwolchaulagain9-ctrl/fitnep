import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../model/dietitians/dietitian_profile.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// Public "Our dietitians" page. Shows names and initials only; profile
/// details are placeholders until approved content is provided.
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
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.goNamed(AppRoutes.welcome);
                }
              },
              icon: const Icon(Icons.arrow_back, size: 20),
              label: const Text('Back'),
            ),
          ),
          const SizedBox(height: 8),
          GradientHeader(
            borderRadius: BorderRadius.circular(24),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Our dietitians',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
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
          const SizedBox(height: 16),
          for (final dietitian in fitnepDietitians) ...[
            _DietitianCard(dietitian: dietitian),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _DietitianCard extends StatelessWidget {
  const _DietitianCard({required this.dietitian});

  final DietitianProfile dietitian;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FitCard(
      child: Row(
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 28,
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.onPrimaryContainer,
              child: Text(
                dietitian.initials,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dietitian.name, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  'FitNep dietitian',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Profile details coming soon.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
