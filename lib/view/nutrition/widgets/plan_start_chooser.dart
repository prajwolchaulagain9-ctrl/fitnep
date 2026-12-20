import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/plan_template.dart';
import '../../../repo/nutrition/plan_template_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/plan_templates.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// How the dietitian starts a new diet plan: blank, or from a template.
/// [template] is null for a blank plan.
typedef PlanStart = ({PlanTemplate? template});

/// Asks how to start a new plan. Both choices open the same Diet Plan
/// Builder. Returns null when the dietitian cancels.
Future<PlanStart?> choosePlanStart(
  BuildContext context, {
  required bool templatesAllowed,
}) async {
  final useTemplate = await showDialog<bool>(
    context: context,
    builder: (_) => _PlanStartDialog(templatesAllowed: templatesAllowed),
  );
  if (useTemplate == null || !context.mounted) return null;
  if (!useTemplate) return (template: null);
  final template = await showDialog<PlanTemplate>(
    context: context,
    builder: (_) => const PlanTemplatePicker(),
  );
  return template == null ? null : (template: template);
}

class _PlanStartDialog extends StatelessWidget {
  const _PlanStartDialog({required this.templatesAllowed});

  final bool templatesAllowed;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('plan_start_dialog'),
    scrollable: true,
    title: const Text('New diet plan'),
    content: SizedBox(
      width: AppLayout.dialogWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          FitActionCard(
            key: const Key('plan_start_blank'),
            icon: Icons.edit_note_rounded,
            title: 'Create new plan',
            subtitle: 'Start from a blank 15-day plan.',
            onTap: () => Navigator.of(context).pop(false),
          ),
          if (templatesAllowed)
            FitActionCard(
              key: const Key('plan_start_template'),
              icon: Icons.library_books_outlined,
              title: 'Use shared template',
              subtitle:
                  'Start from a template. The client gets their own copy.',
              onTap: () => Navigator.of(context).pop(true),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}

/// Lists the shared templates and returns the chosen one with its days.
class PlanTemplatePicker extends ConsumerStatefulWidget {
  const PlanTemplatePicker({super.key});

  @override
  ConsumerState<PlanTemplatePicker> createState() => _PlanTemplatePickerState();
}

class _PlanTemplatePickerState extends ConsumerState<PlanTemplatePicker> {
  String? _loadingId;
  String? _error;

  Future<void> _choose(PlanTemplateSummary summary) async {
    setState(() {
      _loadingId = summary.id;
      _error = null;
    });
    try {
      final template = await ref
          .read(planTemplateRepositoryProvider)
          .get(summary.id);
      if (mounted) Navigator.of(context).pop(template);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingId = null;
        _error = friendlyErrorMessage(error, action: 'open the template');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planTemplatesProvider(false));
    return AlertDialog(
      key: const Key('plan_template_picker'),
      title: const Text('Use shared template'),
      content: SizedBox(
        width: AppLayout.dialogWidth,
        height: 420,
        child: state.when(
          loading: () => const FitLoadingState(label: 'Loading templates…'),
          error: (error, _) => FitErrorState(
            title: 'Templates unavailable',
            message: friendlyErrorMessage(error, action: 'load templates'),
            onRetry: () => ref.invalidate(planTemplatesProvider(false)),
          ),
          data: (library) => library.templates.isEmpty
              ? const FitEmptyState(
                  key: Key('plan_template_picker_empty'),
                  icon: Icons.library_books_outlined,
                  title: 'No templates yet',
                  message: 'Create templates from the template library on your Home.',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: FitErrorText(error),
                      ),
                    Expanded(
                      child: ListView.separated(
                        itemCount: library.templates.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final template = library.templates[index];
                          return PlanTemplateCard(
                            template: template,
                            busy: _loadingId == template.id,
                            onTap: _loadingId == null
                                ? () => _choose(template)
                                : null,
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// One template in a list: name, length, creator and ownership.
class PlanTemplateCard extends StatelessWidget {
  const PlanTemplateCard({
    required this.template,
    required this.onTap,
    this.busy = false,
    super.key,
  });

  final PlanTemplateSummary template;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = template.dayCount == 1 ? '1 day' : '${template.dayCount} days';
    final meals = template.mealCount == 1
        ? '1 meal'
        : '${template.mealCount} meals';
    return FitCard(
      key: Key('plan_template_${template.id}'),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          const IconBadge(
            icon: Icons.library_books_outlined,
            size: AppSizes.badgeSmall,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                Text(template.title, style: theme.textTheme.titleMedium),
                Text('$days · $meals', style: theme.textTheme.bodyMedium),
                if (template.isOwner)
                  const StatusChip(
                    label: 'Created by you',
                    icon: Icons.person_outline_rounded,
                  )
                else
                  Text(
                    template.ownerName.isEmpty
                        ? 'Shared template'
                        : 'By ${template.ownerName}',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          if (busy)
            const FitSpinner(size: AppSizes.icon)
          else if (onTap != null)
            const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }
}
