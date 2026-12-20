import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/diet_plan_conflicts.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// What a dietitian needs from the client's intake while preparing a plan:
/// allergies, restrictions, preferences and goals.
class DietPlanClientContext extends ConsumerWidget {
  const DietPlanClientContext({
    required this.clientId,
    required this.viewerId,
    required this.collapsible,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final bool collapsible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = clientIntakeProvider((
      clientId: clientId,
      viewerId: viewerId,
    ));
    final state = ref.watch(provider);
    final body = state.when(
      skipLoadingOnRefresh: false,
      data: (intake) => _IntakeSummary(intake: intake),
      loading: () => const LinearProgressIndicator(),
      error: (error, _) => FitInlineError(
        message: error is ClientIntakeException
            ? error.message
            : 'Could not load client intake.',
        onRetry: error is! ClientIntakeException || error.canRetry
            ? () => ref.invalidate(provider)
            : null,
      ),
    );
    final title = Text(
      'Client intake',
      style: Theme.of(context).textTheme.titleMedium,
    );
    return FitCard(
      padding: EdgeInsets.zero,
      child: collapsible
          ? ExpansionTile(
              initiallyExpanded: true,
              title: title,
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [body],
            )
          : Padding(
              padding: AppLayout.cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [title, body],
              ),
            ),
    );
  }
}

class _IntakeSummary extends StatelessWidget {
  const _IntakeSummary({required this.intake});

  final ClientIntake intake;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    final preferences = <String>{};
    final restrictions = dietPlanRestrictions(intake).toSet();
    final goals = <String>{};
    for (final section in intake.sections) {
      final name = section.title.toLowerCase();
      for (final field in section.fields) {
        final label = field.label.toLowerCase();
        if (label == 'food preferences' || label == 'dietary preferences') {
          preferences.add(field.value);
        } else if (name == 'goals' || label == 'fitness goals') {
          goals.add(field.value);
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, values) in [
          ('Allergies', intake.allergies),
          ('Dietary restrictions', restrictions),
          ('Food preferences', preferences),
          ('Goals', goals),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: styles.titleSmall),
                Text(
                  values.isEmpty ? 'None recorded' : values.join('\n'),
                  style: styles.bodyMedium,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
