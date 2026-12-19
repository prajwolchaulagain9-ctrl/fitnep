import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/plan_template.dart';
import '../../../repo/nutrition/plan_template_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/plan_templates.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/diet_plan_days_view.dart';
import 'diet_plan_builder_page.dart';
import '../../shared/top_back_button.dart';

/// One shared template: its content, and the actions its viewer may take.
/// Every dietitian can duplicate it; only the creator sees Edit and Delete,
/// and the backend refuses those actions for anyone else.
class PlanTemplateDetailsPage extends ConsumerStatefulWidget {
  const PlanTemplateDetailsPage({required this.templateId, super.key});

  final String templateId;

  @override
  ConsumerState<PlanTemplateDetailsPage> createState() =>
      _PlanTemplateDetailsPageState();
}

class _PlanTemplateDetailsPageState
    extends ConsumerState<PlanTemplateDetailsPage> {
  bool _busy = false;
  String? _error;

  PlanTemplateRepository get _repository =>
      ref.read(planTemplateRepositoryProvider);

  Future<void> _run(String action, Future<void> Function() task) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (error) {
      if (mounted) {
        setState(() => _error = friendlyErrorMessage(error, action: action));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _duplicate(PlanTemplate template) =>
      _run('duplicate the template', () async {
        final copy = await _repository.duplicate(
          template,
          requestId: newPackageRequestId(),
        );
        if (!mounted) return;
        ref.invalidate(planTemplatesProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved “${copy.title}” to your templates.')),
        );
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => PlanTemplateDetailsPage(templateId: copy.id),
          ),
        );
      });

  Future<void> _edit(PlanTemplate template) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanBuilderPage(
          isTemplate: true,
          title: template.title,
          description: template.description,
          initialDays: template.days,
          onSave: (result) async {
            try {
              await _repository.update(
                template,
                PlanTemplateDraft(
                  title: result.title,
                  description: result.description,
                  days: result.days,
                ),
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
    ref.invalidate(planTemplateProvider(widget.templateId));
    ref.invalidate(planTemplatesProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Template saved.')));
  }

  Future<void> _delete(PlanTemplate template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('plan_template_delete_dialog'),
        title: const Text('Delete this template?'),
        content: Text(
          '“${template.title}” will be removed from the shared library for '
          'every dietitian. Client plans already made from it are not '
          'changed. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('plan_template_delete_confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete template'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run('delete the template', () async {
      await _repository.delete(template);
      if (!mounted) return;
      ref.invalidate(planTemplatesProvider);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Template deleted.')));
      Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planTemplateProvider(widget.templateId));
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Template'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: state.when(
          loading: () => const FitLoadingState(label: 'Loading template…'),
          error: (error, _) => FitErrorState(
            key: const Key('plan_template_error'),
            title: 'Template unavailable',
            message: friendlyErrorMessage(error, action: 'open the template'),
            onRetry: () =>
                ref.invalidate(planTemplateProvider(widget.templateId)),
          ),
          data: (template) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FitCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(template.title, style: theme.textTheme.titleLarge),
                    Text(
                      '${template.dayCount == 1 ? '1 day' : '${template.dayCount} days'}'
                      ' · ${template.mealCount == 1 ? '1 meal' : '${template.mealCount} meals'}',
                    ),
                    if (template.isOwner)
                      const StatusChip(
                        label: 'Created by you',
                        icon: Icons.person_outline,
                      )
                    else
                      Text(
                        template.ownerName.isEmpty
                            ? 'Shared template'
                            : 'Created by ${template.ownerName}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    if (template.description.isNotEmpty)
                      Text(template.description),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (!template.isOwner)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Only the dietitian who created this template can edit or '
                    'delete it. Duplicate it to make your own copy.',
                    key: const Key('plan_template_read_only'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('plan_template_duplicate'),
                    onPressed: _busy ? null : () => _duplicate(template),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Duplicate'),
                  ),
                  if (template.isOwner) ...[
                    OutlinedButton.icon(
                      key: const Key('plan_template_edit'),
                      onPressed: _busy ? null : () => _edit(template),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('plan_template_delete'),
                      onPressed: _busy ? null : () => _delete(template),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete'),
                    ),
                  ],
                ],
              ),
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    key: const Key('plan_template_action_error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text('Plan content', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              DietPlanDaysView(days: template.days, showFoodSource: true),
            ],
          ),
        ),
      ),
    );
  }
}
