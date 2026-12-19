import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/nutrition/exchange_list_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import 'exchange_list_form_page.dart';
import '../../shared/top_back_button.dart';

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
    setState(() {
      _list = saved;
      _error = null;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('List updated.')));
  }

  Future<void> _changeStatus() async {
    final archiving = !_list.isArchived;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('exchange_list_status_dialog'),
        title: Text(archiving ? 'Archive this list?' : 'Restore this list?'),
        content: Text(
          archiving
              ? '“${_list.name}” moves to your archive. You can restore it '
                    'later. Plans that already used it are not changed.'
              : '“${_list.name}” returns to your active lists.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('exchange_list_status_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(archiving ? 'Archive' : 'Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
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
      setState(() => _list = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(archiving ? 'List archived.' : 'List restored.'),
        ),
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
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Exchange list'),
        actions: [
          if (!list.isArchived)
            IconButton(
              key: const Key('exchange_list_edit'),
              tooltip: 'Edit list',
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(list.name, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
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
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text('Alternatives', style: theme.textTheme.titleSmall),
              ),
              const SizedBox(height: 4),
              Text(exchangeListDisclaimer, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              for (final alternative in list.alternatives)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ExchangeFoodRow(
                    food: alternative.food,
                    allergenTags: alternative.allergenTags,
                  ),
                ),
              if (_error case final error?) ...[
                const SizedBox(height: 4),
                Text(
                  error,
                  key: const Key('exchange_list_error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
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
        ),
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
    final theme = Theme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      shape: shape,
      child: ListTile(
        shape: shape,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        onTap: onTap,
        title: Text(food.name, style: theme.textTheme.bodyMedium),
        subtitle: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              food.isCustom
                  ? '${food.portionLabel} · Custom'
                  : food.portionLabel,
              style: theme.textTheme.bodySmall,
            ),
            if (allergenTags.isNotEmpty)
              Text(
                'Contains: ${allergenTags.join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
            if (note case final note?)
              Text(note, style: theme.textTheme.bodySmall),
          ],
        ),
        trailing: trailing,
      ),
    );
  }
}
