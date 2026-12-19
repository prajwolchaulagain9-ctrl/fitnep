import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import 'exchange_list_details_page.dart';
import 'exchange_list_form_page.dart';
import '../../shared/top_back_button.dart';

/// The group filter: every list, lists without a group, or one group.
sealed class _GroupFilter {
  const _GroupFilter();
}

class _AllGroups extends _GroupFilter {
  const _AllGroups();
}

class _NoGroup extends _GroupFilter {
  const _NoGroup();
}

class _OneGroup extends _GroupFilter {
  const _OneGroup(this.group);
  final ExchangeFoodGroup group;
}

/// The signed-in dietitian's own exchange lists (US21): food alternatives
/// they choose by hand. Lists are private to their owner and never shown to
/// clients; no nutrition is shown or compared.
class ExchangeListsPage extends ConsumerStatefulWidget {
  const ExchangeListsPage({super.key});

  @override
  ConsumerState<ExchangeListsPage> createState() => _ExchangeListsPageState();
}

class _ExchangeListsPageState extends ConsumerState<ExchangeListsPage> {
  ExchangeListStatus _status = ExchangeListStatus.active;
  _GroupFilter _group = const _AllGroups();

  ExchangeListFilter get _filter => (
    status: _status,
    group: switch (_group) {
      _OneGroup(:final group) => group,
      _ => null,
    },
  );

  Future<void> _refresh() async {
    ref.invalidate(exchangeListsProvider);
    try {
      await ref.read(exchangeListsProvider(_filter).future);
    } catch (_) {
      // The page shows the error state.
    }
  }

  Future<void> _create() async {
    final saved = await Navigator.of(context).push<ExchangeList>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const ExchangeListFormPage(),
      ),
    );
    if (saved == null || !mounted) return;
    ref.invalidate(exchangeListsProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('List saved.')));
  }

  Future<void> _open(ExchangeList list) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ExchangeListDetailsPage(list: list)),
    );
    if (mounted) ref.invalidate(exchangeListsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(exchangeListsProvider(_filter));
    final collection = state.value;
    final canCreate =
        _status == ExchangeListStatus.active &&
        collection != null &&
        !collection.activeFull;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Exchange lists'),
        actions: const [TopBackButton()],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const Key('exchange_lists_new'),
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('New list'),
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
                'Food alternatives you choose for your plans. Your lists are '
                'private to you.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (collection != null) ...[
                _ListCounts(collection: collection),
                const SizedBox(height: 12),
              ],
              _Filters(
                status: _status,
                group: _group,
                onStatus: (status) => setState(() => _status = status),
                onGroup: (group) => setState(() => _group = group),
              ),
              const SizedBox(height: 16),
              ...state.when(
                skipLoadingOnReload: true,
                loading: () => [
                  const FitLoadingState(label: 'Loading your exchange lists…'),
                ],
                error: (error, _) => [
                  FitErrorState(
                    key: const Key('exchange_lists_error'),
                    title: 'Exchange lists unavailable',
                    message: friendlyErrorMessage(
                      error,
                      action: 'load your exchange lists',
                    ),
                    onRetry: () => ref.invalidate(exchangeListsProvider),
                  ),
                ],
                data: (collection) {
                  final lists = [
                    for (final list in collection.lists)
                      if (_group is! _NoGroup || list.foodGroup == null) list,
                  ];
                  if (lists.isEmpty) {
                    return [_EmptyLists(status: _status, group: _group)];
                  }
                  return [
                    for (final list in lists)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ExchangeListCard(
                          list: list,
                          onTap: () => _open(list),
                        ),
                      ),
                  ];
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListCounts extends StatelessWidget {
  const _ListCounts({required this.collection});

  final ExchangeListCollection collection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      key: const Key('exchange_lists_counts'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconBadge(icon: Icons.swap_horiz),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  'Active: ${collection.activeCount} of ${collection.activeMax}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  'Archived: ${collection.archivedCount} of '
                  '${collection.archivedMax}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (collection.activeFull)
                  Text(
                    'You have the most active lists allowed. Archive a list '
                    'before adding another.',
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

class _Filters extends StatelessWidget {
  const _Filters({
    required this.status,
    required this.group,
    required this.onStatus,
    required this.onGroup,
  });

  final ExchangeListStatus status;
  final _GroupFilter group;
  final ValueChanged<ExchangeListStatus> onStatus;
  final ValueChanged<_GroupFilter> onGroup;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Semantics(
        container: true,
        label: 'Status',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in ExchangeListStatus.values)
              ChoiceChip(
                key: Key('exchange_lists_status_${option.apiName}'),
                label: Text(option.label),
                selected: status == option,
                onSelected: (_) => onStatus(option),
              ),
          ],
        ),
      ),
      Semantics(
        container: true,
        label: 'Food group',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              key: const Key('exchange_lists_group_all'),
              label: const Text('All groups'),
              selected: group is _AllGroups,
              onSelected: (_) => onGroup(const _AllGroups()),
            ),
            ChoiceChip(
              key: const Key('exchange_lists_group_none'),
              label: const Text('No group'),
              selected: group is _NoGroup,
              onSelected: (_) => onGroup(const _NoGroup()),
            ),
            for (final option in ExchangeFoodGroup.values)
              ChoiceChip(
                key: Key('exchange_lists_group_${option.apiName}'),
                label: Text(option.label),
                selected: switch (group) {
                  _OneGroup(group: final chosen) => chosen == option,
                  _ => false,
                },
                onSelected: (_) => onGroup(_OneGroup(option)),
              ),
          ],
        ),
      ),
    ],
  );
}

class _EmptyLists extends StatelessWidget {
  const _EmptyLists({required this.status, required this.group});

  final ExchangeListStatus status;
  final _GroupFilter group;

  @override
  Widget build(BuildContext context) => FitEmptyState(
    key: const Key('exchange_lists_empty'),
    icon: Icons.swap_horiz,
    title: group is! _AllGroups
        ? 'No lists in this group'
        : status == ExchangeListStatus.active
        ? 'No exchange lists yet'
        : 'No archived lists',
    message: group is! _AllGroups
        ? 'Choose another food group.'
        : status == ExchangeListStatus.active
        ? 'Tap New list to add food alternatives you use often.'
        : 'Lists you archive appear here and can be restored.',
  );
}

/// An exchange list in the library: name, group, status and how many
/// alternatives it has. No nutrition.
class ExchangeListCard extends StatelessWidget {
  const ExchangeListCard({required this.list, this.onTap, super.key});

  final ExchangeList list;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = list.alternatives.length;
    return FitCard(
      key: Key('exchange_list_${list.id}'),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(list.name, style: theme.textTheme.titleMedium),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (list.foodGroup case final group?)
                StatusChip(label: group.label, tone: FitTone.brand),
              StatusChip(
                label: list.status.label,
                tone: exchangeListStatusTone(list.status),
              ),
            ],
          ),
          Text(
            count == 1 ? '1 alternative' : '$count alternatives',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
