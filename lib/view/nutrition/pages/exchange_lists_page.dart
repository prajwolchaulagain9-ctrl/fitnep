import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/exchange_list.dart';
import '../../../model/nutrition/food_alternative_approval.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../viewmodel/nutrition/food_alternative_history.dart';
import '../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../widgets/alternatives/alternative_controls.dart';
import '../widgets/alternatives/approval_history_tab.dart';
import '../widgets/alternatives/approval_settings_sheet.dart';
import '../widgets/alternatives/food_approvals_tab.dart';
import '../widgets/library_widgets.dart';
import 'exchange_list_details_page.dart';
import 'exchange_list_form_page.dart';
import 'manage_food_alternatives_page.dart';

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

/// The dietitian's exchange lists, swap approval settings and change history.
class ExchangeListsPage extends ConsumerStatefulWidget {
  const ExchangeListsPage({this.destination, super.key});

  final AlternativeDestination? destination;

  @override
  ConsumerState<ExchangeListsPage> createState() => _ExchangeListsPageState();
}

class _ExchangeListsPageState extends ConsumerState<ExchangeListsPage> {
  late AlternativeTab _tab = widget.destination?.tab ?? AlternativeTab.lists;
  late AlternativeClient? _client = widget.destination?.client;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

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
    ref.invalidate(approvalConfigurationProvider(exchangeApprovalScope));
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
    void setClient(AlternativeClient? client) =>
        setState(() => _client = client);
    watchAlternativeClient(ref, context, _client, setClient);
    final body = switch (_tab) {
      AlternativeTab.lists => _myLists(),
      AlternativeTab.approvals => FoodApprovalsTab(
        client: _client,
        onClientChanged: setClient,
      ),
      AlternativeTab.history => ApprovalHistoryTab(
        client: _client,
        onClientChanged: setClient,
        initialFilters:
            widget.destination?.filters ?? emptyApprovalHistoryFilters,
      ),
    };
    return Scaffold(
      appBar: const FitAppBar(title: 'Food Alternatives'),
      body: Column(
        children: [
          FitPageBody(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: _AlternativeTabs(
                selected: _tab,
                onChanged: (tab) => setState(() => _tab = tab),
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _myLists() {
    final state = ref.watch(exchangeListsProvider(_filter));
    final approvals = ref.watch(exchangeApprovalIndexProvider);
    final collection = state.value;
    final canCreate =
        _status == ExchangeListStatus.active &&
        collection != null &&
        !collection.activeFull;
    final emptyLibrary =
        collection?.lists.isEmpty == true &&
        _group is _AllGroups &&
        _query.isEmpty;
    return FitPageList(
      listKey: const PageStorageKey('food_alternatives_my_lists'),
      onRefresh: _refresh,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Exchange lists',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (canCreate)
              TextButton.icon(
                key: const Key('exchange_lists_new'),
                onPressed: _create,
                icon: const Icon(Icons.add_rounded),
                label: const Text('New list'),
              ),
          ],
        ),
        if (state.hasError)
          FitErrorState(
            key: const Key('exchange_lists_error'),
            title: 'Exchange lists unavailable',
            message: friendlyErrorMessage(
              state.error,
              action: 'load your exchange lists',
            ),
            onRetry: () => ref.invalidate(exchangeListsProvider),
          ),
        if (emptyLibrary) _EmptyLists(status: _status, group: _group),
        FitSearchField(
          controller: _search,
          label: 'Search exchange lists',
          hint: 'List or food name',
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
          onClear: () => setState(() => _query = ''),
        ),
        const SizedBox(height: AppSpacing.md),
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
          error: (_, _) => const [],
          data: (collection) {
            final lists = [
              for (final list in collection.lists)
                if ((_group is! _NoGroup || list.foodGroup == null) &&
                    (_query.isEmpty ||
                        list.name.toLowerCase().contains(_query) ||
                        list.alternatives.any(
                          (row) => row.food.name.toLowerCase().contains(_query),
                        )))
                  list,
            ];
            if (lists.isEmpty) {
              if (emptyLibrary) return const [];
              return [
                if (_query.isNotEmpty)
                  const FitEmptyState(
                    title: 'No matching lists',
                    message: 'Try a different list or food name.',
                  )
                else
                  _EmptyLists(status: _status, group: _group),
              ];
            }
            return [
              for (final list in lists)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExchangeListCard(
                    list: list,
                    substitutionStatus: approvals.asData == null
                        ? null
                        : approvalStatus(approvals.value?[list.id], list: list),
                    onTap: () => _open(list),
                    actions: _listActions(
                      list,
                      approvals.asData?.value[list.id],
                      approvals.asData != null,
                    ),
                  ),
                ),
            ];
          },
        ),
        if (approvals.hasError && collection?.lists.isNotEmpty == true)
          FitInlineError(
            message: 'Client substitution statuses could not be loaded.',
            onRetry: () => ref.invalidate(
              approvalConfigurationProvider(exchangeApprovalScope),
            ),
          ),
      ],
    );
  }

  Widget _listActions(
    ExchangeList list,
    FoodAlternativeApproval? approval,
    bool loaded,
  ) {
    final active = approval != null && isActiveApproval(approval);
    final editable =
        loaded &&
        !list.isArchived &&
        (approval == null || isAvailableApproval(approval));
    return PopupMenuButton<String>(
      tooltip: 'Actions for ${list.name}',
      itemBuilder: (_) => [
        if (editable)
          const PopupMenuItem(value: 'manage', child: Text('Manage approval')),
        if (active)
          const PopupMenuItem(value: 'revoke', child: Text('Revoke approval')),
        const PopupMenuItem(value: 'history', child: Text('View history')),
      ],
      onSelected: (action) {
        if (action == 'history') {
          openApprovalHistory(context, exchangeListId: list.id);
        } else {
          showApprovalSettings(
            context,
            ref,
            list: list,
            revoke: action == 'revoke',
            change: (
              kind: FoodAlternativeApprovalKind.exchangeListApproval,
              exchangeListId: list.id,
              clientId: null,
              originalFoodId: null,
              alternativeFoodId: null,
            ),
          );
        }
      },
    );
  }
}

class _AlternativeTabs extends StatelessWidget {
  const _AlternativeTabs({required this.selected, required this.onChanged});
  final AlternativeTab selected;
  final ValueChanged<AlternativeTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 480 &&
            MediaQuery.textScalerOf(context).scale(14) >= 24;
        final items = [
          for (final tab in AlternativeTab.values)
            Semantics(
              selected: selected == tab,
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.fast),
                curve: AppMotion.easeInOut,
                decoration: BoxDecoration(
                  color: selected == tab
                      ? colors.primaryContainer
                      : colors.surfaceContainer,
                  borderRadius: AppRadius.medium,
                ),
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: selected == tab
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: AppSpacing.sm,
                    ),
                  ),
                  onPressed: () => onChanged(tab),
                  child: Text(switch (tab) {
                    AlternativeTab.lists => 'My Lists',
                    AlternativeTab.approvals => 'Approvals',
                    AlternativeTab.history => 'History',
                  }, textAlign: TextAlign.center),
                ),
              ),
            ),
        ];
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: AppRadius.large,
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xxs),
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: items,
                  )
                : Row(
                    children: [for (final item in items) Expanded(child: item)],
                  ),
          ),
        );
      },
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

  String _groupLabel(_GroupFilter option) => switch (option) {
    _AllGroups() => 'All groups',
    _NoGroup() => 'No group',
    _OneGroup(:final group) => group.label,
  };

  @override
  Widget build(BuildContext context) {
    final groups = FitChoiceChips<_GroupFilter>(
      label: 'Food group',
      options: [
        const _AllGroups(),
        const _NoGroup(),
        for (final option in ExchangeFoodGroup.values) _OneGroup(option),
      ],
      selected: group,
      labelOf: _groupLabel,
      keyOf: (option) => Key(switch (option) {
        _AllGroups() => 'exchange_lists_group_all',
        _NoGroup() => 'exchange_lists_group_none',
        _OneGroup(:final group) => 'exchange_lists_group_${group.apiName}',
      }),
      onSelected: onGroup,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        FitChoiceChips(
          label: 'Status',
          options: ExchangeListStatus.values,
          selected: status,
          labelOf: (option) => option.label,
          keyOf: (option) => Key('exchange_lists_status_${option.apiName}'),
          onSelected: onStatus,
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 440 &&
                MediaQuery.textScalerOf(context).scale(14) < 21) {
              return groups;
            }
            return ExpansionTile(
              key: const PageStorageKey('exchange_lists_food_groups'),
              expansionAnimationStyle: alternativeExpansionStyle(context),
              initiallyExpanded: group is! _AllGroups,
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              title: const Text('Food groups'),
              subtitle: Text(_groupLabel(group)),
              children: [groups],
            );
          },
        ),
      ],
    );
  }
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
  const ExchangeListCard({
    required this.list,
    this.onTap,
    this.substitutionStatus,
    this.actions,
    super.key,
  });

  final ExchangeList list;
  final VoidCallback? onTap;
  final String? substitutionStatus;
  final Widget? actions;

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
      caption: [
        count == 1 ? '1 alternative' : '$count alternatives',
        if (substitutionStatus != null) 'Swaps · $substitutionStatus',
      ].join(' · '),
      onTap: onTap,
      trailing: actions,
    );
  }
}
