import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../widgets/library_widgets.dart';
import 'exchange_list_details_page.dart';
import 'exchange_list_form_page.dart';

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

  @override
  bool operator ==(Object other) => other is _OneGroup && other.group == group;

  @override
  int get hashCode => group.hashCode;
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
        .showMessage('List saved.', tone: FitTone.success);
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
      appBar: const FitAppBar(title: 'Exchange lists'),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const Key('exchange_lists_new'),
              onPressed: _create,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New list'),
            )
          : null,
      body: FitPageList(
        onRefresh: _refresh,
        hasFab: canCreate,
        children: [
          Text(
            'Food alternatives you choose for your plans. Your lists are '
            'private to you.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          if (collection != null) ...[
            LibraryUsageCard(
              key: const Key('exchange_lists_counts'),
              icon: Icons.swap_horiz_rounded,
              title:
                  'Active: ${collection.activeCount} of '
                  '${collection.activeMax}',
              subtitle:
                  'Archived: ${collection.archivedCount} of '
                  '${collection.archivedMax}',
              fullMessage: collection.activeFull
                  ? 'You have the most active lists allowed. Archive a '
                        'list before adding another.'
                  : null,
            ),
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
      FitChoiceChips(
        label: 'Status',
        options: ExchangeListStatus.values,
        selected: status,
        labelOf: (option) => option.label,
        keyOf: (option) => Key('exchange_lists_status_${option.apiName}'),
        onSelected: onStatus,
      ),
      FitChoiceChips<_GroupFilter>(
        label: 'Food group',
        options: [
          const _AllGroups(),
          const _NoGroup(),
          for (final option in ExchangeFoodGroup.values) _OneGroup(option),
        ],
        selected: group,
        labelOf: (option) => switch (option) {
          _AllGroups() => 'All groups',
          _NoGroup() => 'No group',
          _OneGroup(:final group) => group.label,
        },
        keyOf: (option) => Key(switch (option) {
          _AllGroups() => 'exchange_lists_group_all',
          _NoGroup() => 'exchange_lists_group_none',
          _OneGroup(:final group) => 'exchange_lists_group_${group.apiName}',
        }),
        onSelected: onGroup,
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
    icon: Icons.swap_horiz_rounded,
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
    final count = list.alternatives.length;
    return LibraryItemCard(
      key: Key('exchange_list_${list.id}'),
      title: list.name,
      chips: [
        if (list.foodGroup case final group?)
          StatusChip(label: group.label, tone: FitTone.brand),
        StatusChip(
          label: list.status.label,
          tone: exchangeListStatusTone(list.status),
        ),
      ],
      caption: count == 1 ? '1 alternative' : '$count alternatives',
      onTap: onTap,
    );
  }
}
