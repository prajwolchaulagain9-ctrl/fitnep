import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/plan_template.dart';
import '../../../repo/nutrition/plan_template_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/plan_templates.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/plan_start_chooser.dart' show PlanTemplateCard;
import 'diet_plan_builder_page.dart';
import 'plan_template_details_page.dart';
import '../../shared/top_back_button.dart';

/// The diet plan template library shared by all dietitians.
class PlanTemplatesPage extends ConsumerStatefulWidget {
  const PlanTemplatesPage({super.key});

  @override
  ConsumerState<PlanTemplatesPage> createState() => _PlanTemplatesPageState();
}

class _PlanTemplatesPageState extends ConsumerState<PlanTemplatesPage> {
  bool _mineOnly = false;

  Future<void> _refresh() async {
    ref.invalidate(planTemplatesProvider);
    try {
      await ref.read(planTemplatesProvider(_mineOnly).future);
    } catch (_) {
      // The page shows the error state.
    }
  }

  Future<void> _create() async {
    final requestId = newPackageRequestId();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanBuilderPage(
          isTemplate: true,
          onSave: (result) async {
            try {
              await ref
                  .read(planTemplateRepositoryProvider)
                  .create(
                    PlanTemplateDraft(
                      title: result.title,
                      description: result.description,
                      days: result.days,
                    ),
                    requestId: requestId,
                  );
              return null;
            } catch (error) {
              return friendlyErrorMessage(error, action: 'save the template');
            }
          },
        ),
      ),
    );
    if (saved != true || !mounted) return;
    ref.invalidate(planTemplatesProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Template saved.')));
  }

  Future<void> _open(PlanTemplateSummary template) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlanTemplateDetailsPage(templateId: template.id),
      ),
    );
    if (mounted) ref.invalidate(planTemplatesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planTemplatesProvider(_mineOnly));
    final library = state.value;
    final canCreate = library != null && !library.ownFull;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Plan templates'),
        actions: const [TopBackButton()],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const Key('plan_templates_new'),
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('New template'),
            )
          : null,
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              96 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Text(
                'Templates are shared with every dietitian. Anyone can use or '
                'duplicate a template; only its creator can edit or delete it. '
                'Client plans made from a template are separate copies.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (library != null) ...[
                FitCard(
                  key: const Key('plan_templates_counts'),
                  child: Row(
                    children: [
                      const IconBadge(icon: Icons.library_books_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(
                              'Your templates: ${library.ownCount} of ${library.ownMax}',
                              style: theme.textTheme.titleSmall,
                            ),
                            if (library.ownFull)
                              Text(
                                'You have the most templates allowed. Delete '
                                'one before adding another.',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Semantics(
                container: true,
                label: 'Show templates',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (label, mine) in const [
                      ('All templates', false),
                      ('My templates', true),
                    ])
                      ChoiceChip(
                        key: Key(
                          'plan_templates_filter_${mine ? 'mine' : 'all'}',
                        ),
                        label: Text(label),
                        selected: _mineOnly == mine,
                        onSelected: (_) => setState(() => _mineOnly = mine),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ...state.when(
                skipLoadingOnReload: true,
                loading: () => [
                  const FitLoadingState(label: 'Loading templates…'),
                ],
                error: (error, _) => [
                  FitErrorState(
                    key: const Key('plan_templates_error'),
                    title: 'Templates unavailable',
                    message: friendlyErrorMessage(
                      error,
                      action: 'load the template library',
                    ),
                    onRetry: () => ref.invalidate(planTemplatesProvider),
                  ),
                ],
                data: (library) => library.templates.isEmpty
                    ? [
                        FitEmptyState(
                          key: const Key('plan_templates_empty'),
                          icon: Icons.library_books_outlined,
                          title: _mineOnly
                              ? 'You have no templates yet'
                              : 'No templates yet',
                          message:
                              'Create a template to reuse a plan structure '
                              'for many clients.',
                        ),
                      ]
                    : [
                        for (final template in library.templates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: PlanTemplateCard(
                              template: template,
                              onTap: () => _open(template),
                            ),
                          ),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
