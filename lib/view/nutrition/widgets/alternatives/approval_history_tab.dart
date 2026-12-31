import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../model/nutrition/food_alternative_approval.dart';
import '../../../../model/shared/nepal_time.dart';
import '../../../../viewmodel/authorization/account_session.dart';
import '../../../../viewmodel/nutrition/food_alternative_history.dart';
import '../../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../../widgets/ui/fitnep_ui.dart';
import '../food_catalogue_picker.dart';
import 'alternative_controls.dart';

class ApprovalHistoryTab extends ConsumerStatefulWidget {
  const ApprovalHistoryTab({
    required this.client,
    required this.onClientChanged,
    this.initialFilters = emptyApprovalHistoryFilters,
    super.key,
  });

  final AlternativeClient? client;
  final ValueChanged<AlternativeClient?> onClientChanged;
  final ApprovalHistoryFilters initialFilters;

  @override
  ConsumerState<ApprovalHistoryTab> createState() => _ApprovalHistoryTabState();
}

class _ApprovalHistoryTabState extends ConsumerState<ApprovalHistoryTab> {
  late ApprovalHistoryFilters _filters = widget.initialFilters;
  bool _includeGeneral = false;

  @override
  void didUpdateWidget(covariant ApprovalHistoryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client?.id != widget.client?.id) {
      _includeGeneral = false;
      if (_filters.eventType != null) {
        _filters = (
          foodId: _filters.foodId,
          exchangeListId: _filters.exchangeListId,
          action: _filters.action,
          eventType: null,
          from: _filters.from,
          through: _filters.through,
        );
      }
    }
  }

  Future<void> _filtersSheet() async {
    final filters = await showAlternativeSheet<ApprovalHistoryFilters>(
      context,
      ref,
      (_) => _HistoryFiltersSheet(
        initial: _filters,
        clientSpecific: widget.client != null,
      ),
      clientId: widget.client?.id,
    );
    if (mounted && filters != null) setState(() => _filters = filters);
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final query = (
      clientId: client?.id,
      includeGeneral: client != null && _includeGeneral,
      filters: _filters,
    );
    final provider = approvalTimelineProvider(query);
    final state = ref.watch(provider);
    if (client != null) listenForClientDenial(ref, provider, client.id);
    final timeline = state.value;
    final catalogue = _filters.foodId == null
        ? null
        : ref.watch(alternativesCatalogueProvider).value;
    final lists = _filters.exchangeListId == null
        ? null
        : ref.watch(alternativeExchangeListsProvider).value;
    final now = nepalWallClock(DateTime.now());
    final entries = state.hasError
        ? const <ApprovalHistoryItem>[]
        : timeline?.entries ?? const [];
    final dayFormat = DateFormat.yMMMd();
    final timeFormat = DateFormat.jm();
    DateTime dateOf(DateTime time) => DateUtils.dateOnly(nepalWallClock(time));
    String heading(DateTime day) => DateUtils.isSameDay(day, now)
        ? 'Today'
        : DateUtils.isSameDay(day, now.subtract(const Duration(days: 1)))
        ? 'Yesterday'
        : dayFormat.format(day);
    return FitPageList(
      key: ValueKey(query),
      onRefresh: () async {
        ref.invalidate(provider);
        try {
          await ref.read(provider.future);
        } catch (_) {
          // The timeline displays the request error.
        }
      },
      children: [
        AlternativeViewingFor(
          client: client,
          onChanged: widget.onClientChanged,
        ),
        if (client != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Include general changes'),
            subtitle: const Text(
              'Also show related changes to general settings.',
            ),
            value: _includeGeneral,
            onChanged: (value) => setState(() => _includeGeneral = value),
          ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            OutlinedButton.icon(
              onPressed: _filtersSheet,
              icon: const Icon(Icons.tune_rounded),
              label: Text(
                _filters == emptyApprovalHistoryFilters
                    ? 'Filters'
                    : 'Filters applied',
              ),
            ),
            if (_filters.foodId != null)
              Chip(
                label: Text(
                  catalogue?[_filters.foodId]?.name ?? 'Selected food',
                ),
              ),
            if (_filters.exchangeListId != null)
              Chip(
                label: Text(
                  lists?[_filters.exchangeListId]?.name ?? 'Selected list',
                ),
              ),
          ],
        ),
        if (state.isLoading && timeline == null)
          const FitLoadingState(label: 'Loading approval history…')
        else if (state.hasError)
          FitErrorState(
            title: 'History unavailable',
            message: approvalError(state.error),
            onRetry: () => ref.invalidate(provider),
          )
        else ...[
          if (state.isLoading)
            const AlternativeProgress(label: 'Refreshing history'),
          if (entries.isEmpty && timeline?.next == null && !state.isLoading)
            FitEmptyState(
              icon: Icons.history_rounded,
              title: client == null
                  ? 'No matching history'
                  : 'No client history available',
              message: _filters == emptyApprovalHistoryFilters
                  ? 'Recorded approval changes will appear here when available.'
                  : 'Adjust the filters to see more activity.',
            ),
          if (entries.isEmpty && timeline?.next != null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
              child: Text(
                'No matches on this page. More history is available.',
              ),
            ),
          for (final (index, item) in entries.indexed) ...[
            if (index == 0 ||
                dateOf(entries[index - 1].time) != dateOf(item.time))
              Padding(
                padding: const EdgeInsets.only(
                  top: AppSpacing.lg,
                  bottom: AppSpacing.xs,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    heading(dateOf(item.time)),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            ListTile(
              key: ValueKey((item.relationship.kind, item.id)),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                item.action.added
                    ? Icons.add_circle_outline_rounded
                    : item.action.updated
                    ? Icons.tune_rounded
                    : Icons.remove_circle_outline_rounded,
              ),
              title: Text(historyItemTitle(item)),
              subtitle: Text(
                [
                  _historySubject(item),
                  [
                    if (item.client?.scope ==
                        FoodAlternativeClientHistoryScope.general)
                      'General change',
                    if (item.general?.after.audience case final audience?)
                      audienceLabel(audience),
                    timeFormat.format(nepalWallClock(item.time)),
                  ].join(' · '),
                ].join('\n'),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showAlternativeSheet<void>(
                context,
                ref,
                (_) => _HistoryDetails(item: item, client: client),
                clientId: client?.id,
              ),
            ),
            const Divider(height: 1),
          ],
          if (timeline?.loadingMore == true)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: AlternativeProgress(label: 'Loading more history'),
            )
          else if (timeline?.pageError != null)
            FitInlineError(
              message: approvalError(timeline?.pageError),
              onRetry: ref.read(provider.notifier).loadMore,
            )
          else if (timeline?.next != null)
            TextButton.icon(
              onPressed: state.isLoading
                  ? null
                  : ref.read(provider.notifier).loadMore,
              icon: const Icon(Icons.expand_more_rounded),
              label: const Text('Load more history'),
            ),
        ],
      ],
    );
  }
}

String _actionLabel(FoodAlternativeApprovalAction action) => switch (action) {
  FoodAlternativeApprovalAction.foodApprovalAdded => 'Alternative approved',
  FoodAlternativeApprovalAction.foodApprovalRemoved =>
    'Alternative approval revoked',
  FoodAlternativeApprovalAction.foodApprovalUpdated =>
    'Alternative audience updated',
  FoodAlternativeApprovalAction.exchangeListApprovalAdded =>
    'Exchange list approved',
  FoodAlternativeApprovalAction.exchangeListApprovalRemoved =>
    'Exchange list approval revoked',
  FoodAlternativeApprovalAction.exchangeListApprovalUpdated =>
    'Exchange list audience updated',
  FoodAlternativeApprovalAction.foodPairExclusionAdded => 'Alternative blocked',
  FoodAlternativeApprovalAction.foodPairExclusionRemoved =>
    'Food-pair block removed',
  FoodAlternativeApprovalAction.clientExclusionAdded =>
    'Client exclusion added',
  FoodAlternativeApprovalAction.clientExclusionRemoved =>
    'Client exclusion removed',
};

String _eventLabel(
  FoodAlternativeClientHistoryEventType event,
) => switch (event) {
  FoodAlternativeClientHistoryEventType.created => 'Approval created',
  FoodAlternativeClientHistoryEventType.revoked => 'Approval revoked',
  FoodAlternativeClientHistoryEventType.reactivated => 'Approval reactivated',
  FoodAlternativeClientHistoryEventType.audienceChanged => 'Audience changed',
  FoodAlternativeClientHistoryEventType.clientReselected => 'Client reselected',
  FoodAlternativeClientHistoryEventType.exclusionAdded => 'Exclusion added',
  FoodAlternativeClientHistoryEventType.exclusionRemoved => 'Exclusion removed',
};

String historyItemTitle(ApprovalHistoryItem item) {
  final client = item.client;
  if (client?.eventType ==
      FoodAlternativeClientHistoryEventType.clientReselected) {
    return 'Client approval selection renewed';
  }
  if (client?.eventType == FoodAlternativeClientHistoryEventType.reactivated ||
      (item.action.added &&
          item.action.kind.supportsAudience &&
          item.general?.before?.status ==
              FoodAlternativeApprovalStatus.revoked)) {
    return 'Approval reactivated';
  }
  if (client?.eventType ==
          FoodAlternativeClientHistoryEventType.audienceChanged &&
      client?.scope == FoodAlternativeClientHistoryScope.clientSpecific) {
    final previous = client?.before?.clientConfiguration;
    final current = client?.after.clientConfiguration;
    if (previous != current) {
      return switch (current) {
        FoodAlternativeHistoricalClientConfiguration.explicitlyIncluded =>
          'Client added to selected audience',
        FoodAlternativeHistoricalClientConfiguration.explicitlyExcluded =>
          'Client excluded from audience',
        _
            when previous ==
                FoodAlternativeHistoricalClientConfiguration
                    .explicitlyIncluded =>
          'Client removed from selected audience',
        _
            when previous ==
                FoodAlternativeHistoricalClientConfiguration
                    .explicitlyExcluded =>
          'Client removed from audience exclusions',
        _ => _actionLabel(item.action),
      };
    }
  }
  return _actionLabel(item.action);
}

String _historySubject(ApprovalHistoryItem item) {
  final relation = item.relationship;
  final labels = {
    ...?item.general?.before?.foodLabels,
    ...?item.client?.before?.foodLabels,
    ...?item.general?.after.foodLabels,
    ...?item.client?.after.foodLabels,
  };
  final list =
      item.general?.after.exchangeListName ??
      item.client?.after.exchangeListName ??
      item.general?.before?.exchangeListName ??
      item.client?.before?.exchangeListName;
  final original = labels[relation.originalFoodId];
  final alternative = labels[relation.alternativeFoodId];
  return [
    if (relation.originalFoodId != null && relation.alternativeFoodId != null)
      '${original ?? 'Unavailable food'} → ${alternative ?? 'Unavailable food'}'
    else if (relation.alternativeFoodId != null)
      alternative ?? 'Unavailable food',
    ?list,
    if (relation.kind == FoodAlternativeApprovalKind.clientExclusion &&
        relation.originalFoodId == null &&
        relation.exchangeListId == null)
      'Across the client’s plan',
  ].join(' · ');
}

class _HistoryDetails extends ConsumerWidget {
  const _HistoryDetails({required this.item, this.client});
  final ApprovalHistoryItem item;
  final AlternativeClient? client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final time = nepalWallClock(item.time);
    final account = ref.watch(accountSessionProvider).asData?.value;
    final actorId = item.general?.actorId ?? item.client?.actorId;
    return FitSheetBody(
      title: historyItemTitle(item),
      children: [
        Text(
          _historySubject(item),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '${DateFormat.yMMMd().format(time)} · ${DateFormat.jm().format(time)} Nepal time',
        ),
        if (account != null && actorId == account.id)
          Text('Recorded by ${account.fullName}'),
        if (client != null)
          Text(
            item.client?.scope == FoodAlternativeClientHistoryScope.general
                ? 'General change · viewed for ${client!.name ?? 'selected client'}'
                : 'Client change · ${client!.name ?? 'Selected client'}',
          ),
        const SizedBox(height: AppSpacing.lg),
        for (final previous in [true, false]) ...[
          SectionHeader(
            title: previous
                ? 'Previous configuration'
                : 'Updated configuration',
          ),
          Padding(
            padding: const EdgeInsets.only(
              top: AppSpacing.xs,
              bottom: AppSpacing.md,
            ),
            child: Text(switch (item.general) {
              final general? => _generalConfiguration(
                previous ? general.before : general.after,
              ),
              _ => _clientConfiguration(previous),
            }),
          ),
        ],
        if (item.general?.reason case final reason?) ...[
          const SectionHeader(title: 'Private note'),
          const SizedBox(height: AppSpacing.xs),
          Text(reason),
        ],
      ],
    );
  }

  String _generalConfiguration(FoodAlternativeApprovalSnapshot? snapshot) {
    if (snapshot == null) return 'No saved configuration';
    final audience = snapshot.audience;
    final obsolete = audience?.obsoleteCount ?? 0;
    return [
      snapshot.status == FoodAlternativeApprovalStatus.revoked
          ? 'Revoked'
          : 'Active',
      if (item.relationship.kind.supportsAudience) audienceLabel(audience),
      if (obsolete > 0)
        '$obsolete unavailable ${obsolete == 1 ? 'selection' : 'selections'}',
    ].join(' · ');
  }

  String _clientConfiguration(bool previous) {
    final event = item.client!;
    final snapshot = previous ? event.before : event.after;
    if (snapshot == null) return 'No saved configuration';
    if (!item.relationship.kind.supportsAudience) {
      final removed = previous == item.action.added;
      return item.relationship.kind ==
              FoodAlternativeApprovalKind.foodPairExclusion
          ? (removed ? 'Block removed' : 'Blocked')
          : (removed ? 'Exclusion removed' : 'Excluded');
    }
    final revoked = previous
        ? event.eventType == FoodAlternativeClientHistoryEventType.reactivated
        : event.eventType == FoodAlternativeClientHistoryEventType.revoked;
    return [
      if (item.relationship.kind.supportsAudience)
        revoked ? 'Revoked' : 'Active',
      if (snapshot.audienceMode case final mode?) audienceModeLabel(mode),
      if (snapshot.clientConfiguration case final configuration?)
        switch (configuration) {
          FoodAlternativeHistoricalClientConfiguration.explicitlyIncluded =>
            'Client explicitly included',
          FoodAlternativeHistoricalClientConfiguration.explicitlyExcluded =>
            'Client explicitly excluded',
          FoodAlternativeHistoricalClientConfiguration
              .notExplicitlyConfigured =>
            'Client not individually selected',
        },
    ].join(' · ');
  }
}

class _HistoryFiltersSheet extends ConsumerStatefulWidget {
  const _HistoryFiltersSheet({
    required this.initial,
    required this.clientSpecific,
  });
  final ApprovalHistoryFilters initial;
  final bool clientSpecific;

  @override
  ConsumerState<_HistoryFiltersSheet> createState() =>
      _HistoryFiltersSheetState();
}

class _HistoryFiltersSheetState extends ConsumerState<_HistoryFiltersSheet> {
  late String? _food = widget.initial.foodId;
  late String? _list = widget.initial.exchangeListId;
  late FoodAlternativeApprovalAction? _action = widget.initial.action;
  late FoodAlternativeClientHistoryEventType? _event = widget.initial.eventType;
  late String? _from = widget.initial.from;
  late String? _through = widget.initial.through;

  Future<void> _date({required bool start}) async {
    final now = DateUtils.dateOnly(nepalWallClock(DateTime.now()));
    final first = start
        ? DateTime(2020)
        : DateTime.tryParse(_from ?? '') ?? DateTime(2020);
    final last = start ? DateTime.tryParse(_through ?? '') ?? now : now;
    final date = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      currentDate: now,
      initialDate: DateTime.tryParse((start ? _from : _through) ?? '') ?? last,
      helpText: start
          ? 'History start date (Nepal)'
          : 'History end date (Nepal)',
    );
    if (!mounted || date == null) return;
    setState(() {
      final formatted = DateFormat('yyyy-MM-dd').format(date);
      if (start) {
        _from = formatted;
      } else {
        _through = formatted;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalogue = _food == null
        ? null
        : ref.watch(alternativesCatalogueProvider).value;
    final lists = ref.watch(alternativeExchangeListsProvider);
    final label = catalogue?[_food]?.name ?? 'Selected food';
    return FitSheetBody(
      title: 'History filters',
      trailing: TextButton(
        onPressed: () => setState(() {
          _food = _list = _from = _through = null;
          _action = null;
          _event = null;
        }),
        child: const Text('Reset'),
      ),
      footer: FilledButton(
        onPressed: () => Navigator.pop(context, (
          foodId: _food,
          exchangeListId: _list,
          action: _action,
          eventType: _event,
          from: _from,
          through: _through,
        )),
        child: const Text('Apply filters'),
      ),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_food == null ? 'Choose food' : label),
          leading: const Icon(Icons.search_rounded),
          onTap: () async {
            final food = await pickAlternativeCatalogueFood(context);
            if (mounted && food != null) setState(() => _food = food.id);
          },
          trailing: _food == null
              ? null
              : IconButton(
                  tooltip: 'Clear food filter',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() => _food = null),
                ),
        ),
        lists.when(
          loading: () =>
              const AlternativeProgress(label: 'Loading exchange lists'),
          error: (error, _) => FitInlineError(
            message: 'Could not load exchange lists.',
            onRetry: () => ref.invalidate(alternativeExchangeListsProvider),
          ),
          data: (lists) => DropdownButtonFormField<String?>(
            key: ValueKey(_list),
            initialValue: _list,
            isExpanded: true,
            itemHeight: null,
            isDense: false,
            decoration: const InputDecoration(labelText: 'Exchange list'),
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Any exchange list'),
              ),
              if (_list != null && !lists.containsKey(_list))
                DropdownMenuItem(
                  value: _list,
                  child: const Text('Unavailable list'),
                ),
              for (final list in lists.values)
                DropdownMenuItem(value: list.id, child: Text(list.name)),
            ],
            onChanged: (value) => setState(() => _list = value),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<FoodAlternativeApprovalAction?>(
          key: ValueKey(_action),
          initialValue: _action,
          isExpanded: true,
          itemHeight: null,
          isDense: false,
          decoration: const InputDecoration(labelText: 'Action'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Any action')),
            for (final action in FoodAlternativeApprovalAction.values)
              DropdownMenuItem(
                value: action,
                child: Text(_actionLabel(action)),
              ),
          ],
          onChanged: (value) => setState(() => _action = value),
        ),
        if (widget.clientSpecific) ...[
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<FoodAlternativeClientHistoryEventType?>(
            key: ValueKey(_event),
            initialValue: _event,
            isExpanded: true,
            itemHeight: null,
            isDense: false,
            decoration: const InputDecoration(labelText: 'Event'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Any event')),
              for (final event in FoodAlternativeClientHistoryEventType.values)
                DropdownMenuItem(value: event, child: Text(_eventLabel(event))),
            ],
            onChanged: (value) => setState(() => _event = value),
          ),
        ],
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('From date'),
          subtitle: Text(_from ?? 'Any start date'),
          trailing: const Icon(Icons.calendar_today_outlined),
          onTap: () => _date(start: true),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Through date'),
          subtitle: Text(_through ?? 'Any end date'),
          trailing: const Icon(Icons.calendar_today_outlined),
          onTap: () => _date(start: false),
        ),
      ],
    );
  }
}
