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
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _StartOption(
            key: const Key('plan_start_blank'),
            icon: Icons.edit_note_rounded,
            title: 'Create new plan',
            message: 'Start from a blank 15-day plan.',
            onTap: () => Navigator.of(context).pop(false),
          ),
          if (templatesAllowed)
            _StartOption(
              key: const Key('plan_start_template'),
              icon: Icons.library_books_outlined,
              title: 'Use shared template',
              message: 'Start from a template. The client gets their own copy.',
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

class _StartOption extends StatelessWidget {
  const _StartOption({
    required this.icon,
    required this.title,
    required this.message,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FitCard(
    padding: EdgeInsets.zero,
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: IconBadge(icon: icon),
      title: Text(title),
      subtitle: Text(message),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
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
        width: 480,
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
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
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
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const IconBadge(icon: Icons.library_books_outlined, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(template.title, style: theme.textTheme.titleSmall),
                    Text('$days · $meals', style: theme.textTheme.bodyMedium),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (template.isOwner)
                          const StatusChip(
                            label: 'Created by you',
                            icon: Icons.person_outline,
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
                  ],
                ),
              ),
              if (busy)
                const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              else if (onTap != null)
                const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
