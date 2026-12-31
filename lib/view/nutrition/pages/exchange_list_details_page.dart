import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/nutrition/exchange_list_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../model/nutrition/food_alternative_approval.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../widgets/library_widgets.dart';
import '../widgets/alternatives/alternative_controls.dart';
import '../widgets/alternatives/approval_settings_sheet.dart';
import 'manage_food_alternatives_page.dart';
import 'exchange_list_form_page.dart';

/// Shown wherever alternatives are listed: FitNEP stores the dietitian's
/// choices and never compares them.
const exchangeListDisclaimer =
    'You choose each alternative and its portion. FitNEP does not check that '
    'alternatives are nutritionally equivalent.';

/// One exchange list: description and the alternatives with their portions
/// and allergen tags. No nutrition is shown. Active lists can be edited or
/// archived; archived lists can be restored.
class ExchangeListDetailsPage extends ConsumerStatefulWidget {
  const ExchangeListDetailsPage({required this.list, super.key});

  final ExchangeList list;

  @override
  ConsumerState<ExchangeListDetailsPage> createState() =>
      _ExchangeListDetailsPageState();
}

class _ExchangeListDetailsPageState
    extends ConsumerState<ExchangeListDetailsPage> {
  late ExchangeList _list = widget.list;
  bool _busy = false;
  String? _error;

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<ExchangeList>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ExchangeListFormPage(list: _list),
      ),
    );
    if (saved == null || !mounted) return;
    ref.invalidate(exchangeListsProvider);
    ref.invalidate(approvalConfigurationProvider(exchangeApprovalScope));
    ref.invalidate(approvalConfigurationProvider(generalApprovalScope));
    setState(() {
      _list = saved;
      _error = null;
    });
    ScaffoldMessenger.of(context)
        .showMessage('List updated.', tone: FitTone.success);
  }

  Future<void> _changeStatus() async {
    final archiving = !_list.isArchived;
    final confirmed = await confirmAction(
      context,
      dialogKey: const Key('exchange_list_status_dialog'),
      confirmKey: const Key('exchange_list_status_confirm'),
      title: archiving ? 'Archive this list?' : 'Restore this list?',
      message: archiving
          ? '“${_list.name}” moves to your archive. You can restore it '
                'later. Plans that already used it are not changed.'
          : '“${_list.name}” returns to your active lists.',
      confirmLabel: archiving ? 'Archive' : 'Restore',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repository = ref.read(exchangeListRepositoryProvider);
    try {
      final updated = archiving
          ? await repository.archive(_list)
          : await repository.restore(_list);
      if (!mounted) return;
      ref.invalidate(exchangeListsProvider);
      ref.invalidate(approvalConfigurationProvider(exchangeApprovalScope));
      ref.invalidate(approvalConfigurationProvider(generalApprovalScope));
      setState(() => _list = updated);
      ScaffoldMessenger.of(context).showMessage(
        archiving ? 'List archived.' : 'List restored.',
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyErrorMessage(
          error,
          action: archiving ? 'archive this list' : 'restore this list',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      appBar: FitAppBar(
        title: 'Exchange list',
        actions: [
          if (!list.isArchived)
            IconButton(
              key: const Key('exchange_list_edit'),
              tooltip: 'Edit list',
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
      ),
      body: FitPageScroll(
        children: [
          LibraryItemHeading(
            title: list.name,
            chips: [
              if (list.foodGroup case final group?)
                StatusChip(label: group.label, tone: FitTone.brand),
              StatusChip(
                label: list.status.label,
                tone: exchangeListStatusTone(list.status),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FitCard(
            key: const Key('exchange_list_description'),
            child: Text(list.description),
          ),
          const SizedBox(height: AppSpacing.section),
          _ListSubstitutionSettings(list: list, enabled: !_busy),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(
            title: 'Alternatives',
            subtitle: exchangeListDisclaimer,
          ),
          const SizedBox(height: AppSpacing.md),
          for (final alternative in list.alternatives)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ExchangeFoodRow(
                food: alternative.food,
                allergenTags: alternative.allergenTags,
              ),
            ),
          if (_error case final error?)
            FitErrorText(error, key: const Key('exchange_list_error')),
          const SizedBox(height: 16),
          if (list.isArchived)
            FilledButton.icon(
              key: const Key('exchange_list_restore'),
              onPressed: _busy ? null : _changeStatus,
              icon: const Icon(Icons.unarchive_outlined),
              label: const Text('Restore list'),
            )
          else
            OutlinedButton.icon(
              key: const Key('exchange_list_archive'),
              onPressed: _busy ? null : _changeStatus,
              icon: const Icon(Icons.archive_outlined),
              label: const Text('Archive list'),
            ),
        ],
      ),
    );
  }
}

/// A food alternative: name, portion, "Custom" and allergen tags. Never
/// nutrition, so no two alternatives can be read as compared.
class ExchangeFoodRow extends StatelessWidget {
  const ExchangeFoodRow({
    required this.food,
    this.allergenTags = const [],
    this.note,
    this.onTap,
    this.trailing,
    super.key,
  });

  final DietPlanFood food;
  final List<String> allergenTags;

  /// An extra line under the portion, such as how many lists hold the food.
  final String? note;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return FitPanelTile(
      title: food.name,
      details: [
        Text(
          food.isCustom ? '${food.portionLabel} · Custom' : food.portionLabel,
        ),
        if (allergenTags.isNotEmpty)
          Text('Contains: ${allergenTags.join(', ')}'),
        if (note case final note?) Text(note),
      ],
      trailing: trailing,
      onTap: onTap,
    );
  }
}

class _ListSubstitutionSettings extends ConsumerWidget {
  const _ListSubstitutionSettings({required this.list, required this.enabled});
  final ExchangeList list;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(exchangeApprovalIndexProvider);
    final approval = state.asData?.value[list.id];
    final archived = list.isArchived;
    final active = approval != null && isActiveApproval(approval);
    final available =
        !archived && (approval == null || isAvailableApproval(approval));
    final status = approvalStatus(approval, list: list);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        const SectionHeader(title: 'Client substitutions'),
        if (state.isLoading)
          const AlternativeProgress(
            label: 'Loading client substitution settings',
          )
        else if (state.hasError)
          FitInlineError(
            message: 'Could not load client substitution settings.',
            onRetry: () => ref.invalidate(
              approvalConfigurationProvider(exchangeApprovalScope),
            ),
          )
        else ...[
          Text(
            active && available ? 'Approved · $status' : status,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(
            archived
                ? 'Archived lists cannot grant swap approval.'
                : !available
                ? 'The list or its food references are unavailable for swaps.'
                : active
                ? 'Eligible foods in this list can be used as alternatives for the configured clients.'
                : 'This list is available for planning. Approve it to allow eligible foods as client swaps.',
          ),
          if (archived && active)
            Text('Saved audience · ${audienceLabel(approval.audience)}'),
          if ((approval?.audience?.obsoleteCount ?? 0) > 0)
            const Text('Some previous client selections require review.'),
        ],
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            if (state.asData != null && available)
              OutlinedButton(
                onPressed: enabled
                    ? () => showApprovalSettings(
                        context,
                        ref,
                        list: list,
                        change: (
                          kind:
                              FoodAlternativeApprovalKind.exchangeListApproval,
                          exchangeListId: list.id,
                          clientId: null,
                          originalFoodId: null,
                          alternativeFoodId: null,
                        ),
                      )
                    : null,
                child: const Text('Manage approval'),
              ),
            if (active)
              TextButton(
                onPressed: enabled
                    ? () => showApprovalSettings(
                        context,
                        ref,
                        change: approvalChangeFor(approval),
                        list: list,
                        revoke: true,
                      )
                    : null,
                child: const Text('Revoke approval'),
              ),
            TextButton(
              onPressed: () =>
                  openApprovalHistory(context, exchangeListId: list.id),
              child: const Text('View history'),
            ),
          ],
        ),
      ],
    );
  }
}
