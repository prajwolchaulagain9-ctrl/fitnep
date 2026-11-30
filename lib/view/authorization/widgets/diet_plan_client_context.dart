import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/health_assessment/client_intake.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';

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
      error: (error, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            error is ClientIntakeException
                ? error.message
                : 'Could not load client intake.',
          ),
          if (error is! ClientIntakeException || error.canRetry)
            TextButton(
              onPressed: () => ref.invalidate(provider),
              child: const Text('Retry intake'),
            ),
        ],
      ),
    );
    final title = Text(
      'Client intake',
      style: Theme.of(context).textTheme.titleMedium,
    );
    return Card.filled(
      margin: EdgeInsets.zero,
      child: collapsible
          ? ExpansionTile(
              initiallyExpanded: true,
              shape: const Border(),
              title: title,
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [body],
            )
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [title, const SizedBox(height: 12), body],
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
    final restrictions = <String>{};
    final goals = <String>{};
    for (final section in intake.sections) {
      final name = section.title.toLowerCase();
      for (final field in section.fields) {
        final label = field.label.toLowerCase();
        if (label == 'food preferences' || label == 'dietary preferences') {
          preferences.add(field.value);
        } else if (name == 'restrictions' || label == 'dietary restrictions') {
          restrictions.add(field.value);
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
