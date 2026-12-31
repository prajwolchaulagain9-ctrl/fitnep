import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../model/nutrition/food_alternative_approval.dart';
import '../../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../../widgets/ui/fitnep_ui.dart';
import '../../pages/manage_food_alternatives_page.dart';
import '../food_catalogue_picker.dart';
import 'alternative_controls.dart';
import 'approval_settings_sheet.dart';

class FoodApprovalsTab extends ConsumerStatefulWidget {
  const FoodApprovalsTab({
    required this.client,
    required this.onClientChanged,
    super.key,
  });

  final AlternativeClient? client;
  final ValueChanged<AlternativeClient?> onClientChanged;

  @override
  ConsumerState<FoodApprovalsTab> createState() => _FoodApprovalsTabState();
}

class _FoodApprovalsTabState extends ConsumerState<FoodApprovalsTab> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  ApprovalFilter _filter = ApprovalFilter.all;
  bool _choosing = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _applySearch() {
    _debounce?.cancel();
    setState(() => _query = _search.text.trim());
  }

  Future<void> _add() async {
    if (_choosing) return;
    final client = widget.client;
    setState(() => _choosing = true);
    try {
      final foods = ref
          .read(alternativesCatalogueProvider)
          .asData
          ?.value
          .values;
      final original = await pickAlternativeCatalogueFood(
        context,
        initialFoods: foods,
      );
      if (!mounted || original == null || client != widget.client) return;
      final alternative = await pickAlternativeCatalogueFood(
        context,
        excludedFoodId: original.id,
        initialFoods: foods,
      );
      if (!mounted || alternative == null || client != widget.client) return;
      await showPairSettings(
        context,
        ref,
        kind: FoodAlternativeApprovalKind.foodApproval,
        originalId: original.id,
        alternativeId: alternative.id,
        original: original,
        alternative: alternative,
        client: client,
      );
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final provider = approvalConfigurationProvider(generalApprovalScope);
    final personalProvider = approvalConfigurationProvider((
      clientId: client?.id,
      kind: null,
    ));
    final general = ref.watch(provider);
    final personal = client == null ? null : ref.watch(personalProvider);
    final catalogue = ref.watch(alternativesCatalogueProvider);
    final lists = ref.watch(alternativeExchangeListsProvider);
    if (client != null) listenForClientDenial(ref, personalProvider, client.id);
    final error =
        general.error ?? personal?.error ?? catalogue.error ?? lists.error;
    final pending =
        general.value == null ||
        catalogue.value == null ||
        lists.value == null ||
        client != null && personal?.value == null;

    Future<void> refresh() async {
      ref.invalidate(provider);
      if (client != null) ref.invalidate(personalProvider);
      ref.invalidate(alternativesCatalogueProvider);
      ref.invalidate(exchangeListsProvider);
      try {
        await ref.read(provider.future);
      } catch (_) {
        // The page shows the request error.
      }
    }

    final foods = catalogue.value ?? const {};
    final memberships = lists.value ?? const {};
    final groups = error != null || pending
        ? const <AlternativeGroup>[]
        : groupApprovalFoods(
            records: [...general.value!, ...?personal?.value],
            catalogue: foods,
            lists: memberships,
            query: _query,
            filter: _filter,
          );
    final unavailableLists = [
      if (!pending && error == null && _query.isEmpty)
        for (final approval in general.value!)
          if (approval.relationship.kind ==
                  FoodAlternativeApprovalKind.exchangeListApproval &&
              !memberships.containsKey(approval.relationship.exchangeListId) &&
              matchesApprovalFilter(approval, _filter))
            approval,
    ];
    final clientExclusions =
        personal?.value?.where((row) {
          final relationship = row.relationship;
          if (!matchesApprovalFilter(row, _filter) ||
              relationship.originalFoodId != null) {
            return false;
          }
          final name = foods[relationship.alternativeFoodId]?.name ?? '';
          return name.toLowerCase().contains(_query.toLowerCase());
        }).toList() ??
        const [];
    return FitPageList(
      listKey: const PageStorageKey('food_approvals_list'),
      onRefresh: refresh,
      children: [
        AlternativeViewingFor(
          client: client,
          onChanged: widget.onClientChanged,
        ),
        const SizedBox(height: AppSpacing.md),
        FitSearchField(
          controller: _search,
          label: MediaQuery.textScalerOf(context).scale(14) >= 24
              ? 'Search'
              : 'Search foods or alternatives',
          hint: 'Food or alternative name',
          onChanged: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 250), _applySearch);
          },
          onSubmitted: (_) => _applySearch(),
          onClear: _applySearch,
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            FilledButton.icon(
              onPressed: pending || error != null || _choosing ? null : _add,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add approval'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final filter = await showAlternativeSheet<ApprovalFilter>(
                  context,
                  ref,
                  (context) => FitSheetBody(
                    title: 'Filter approvals',
                    children: [
                      FitChoiceChips(
                        options: ApprovalFilter.values,
                        selected: _filter,
                        labelOf: _filterLabel,
                        onSelected: (value) => Navigator.pop(context, value),
                      ),
                    ],
                  ),
                );
                if (mounted && filter != null) setState(() => _filter = filter);
              },
              icon: const Icon(Icons.tune_rounded),
              label: Text(
                _filter == ApprovalFilter.all
                    ? 'Filter'
                    : _filterLabel(_filter),
              ),
            ),
          ],
        ),
        if (error != null)
          FitErrorState(
            title: 'Could not load approvals',
            message: approvalError(error),
            onRetry: refresh,
          )
        else if (pending)
          const FitLoadingState(label: 'Loading approval settings…')
        else ...[
          if (client != null)
            const Padding(
              padding: EdgeInsets.only(top: AppSpacing.md),
              child: Text(
                'Open a food to check its approval availability for this client.',
              ),
            ),
          if (groups.isEmpty &&
              clientExclusions.isEmpty &&
              unavailableLists.isEmpty)
            FitEmptyState(
              icon: Icons.swap_horiz_rounded,
              title: _query.isEmpty && _filter == ApprovalFilter.all
                  ? 'No approval settings yet'
                  : 'No matching foods',
              message: _query.isEmpty && _filter == ApprovalFilter.all
                  ? 'Add a directional food approval or manage an exchange list in My Lists.'
                  : 'Try a different search or filter.',
            ),
          if (groups.isNotEmpty) const SizedBox(height: AppSpacing.md),
          for (final group in groups) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restaurant_outlined),
              title: Text(foods[group.foodId]?.name ?? 'Unavailable food'),
              subtitle: Text(
                [
                  group.alternativeIds
                      .map((id) => foods[id]?.name ?? 'Unavailable food')
                      .take(3)
                      .join(', '),
                  if (client == null) _groupSummary(group),
                ].where((line) => line.isNotEmpty).join('\n'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => openFoodAlternativeManagement(
                context,
                foodId: group.foodId,
                client: client,
              ),
              trailing: PopupMenuButton<String>(
                tooltip:
                    'Actions for ${foods[group.foodId]?.name ?? 'unavailable food'}',
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'manage',
                    child: Text('Manage alternatives'),
                  ),
                  PopupMenuItem(value: 'history', child: Text('View history')),
                ],
                onSelected: (value) {
                  if (value == 'manage') {
                    openFoodAlternativeManagement(
                      context,
                      foodId: group.foodId,
                      client: client,
                    );
                  } else {
                    openApprovalHistory(
                      context,
                      client: client,
                      foodId: group.foodId,
                    );
                  }
                },
              ),
            ),
            const Divider(height: 1),
          ],
          if (unavailableLists.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            const SectionHeader(title: 'Unavailable exchange lists'),
            for (final approval in unavailableLists)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber_rounded),
                title: const Text('Exchange list unavailable'),
                subtitle: Text(
                  isActiveApproval(approval) ? 'Saved approval' : 'Revoked',
                ),
                onTap: () => openApprovalHistory(
                  context,
                  client: client,
                  exchangeListId: approval.relationship.exchangeListId,
                ),
                trailing: isActiveApproval(approval)
                    ? PopupMenuButton<String>(
                        tooltip: 'Unavailable exchange list actions',
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'revoke',
                            child: Text('Revoke approval'),
                          ),
                        ],
                        onSelected: (_) => showApprovalSettings(
                          context,
                          ref,
                          change: approvalChangeFor(approval),
                          revoke: true,
                        ),
                      )
                    : null,
              ),
          ],
          if (clientExclusions.isNotEmpty && client != null) ...[
            const SizedBox(height: AppSpacing.lg),
            const SectionHeader(title: 'Client exclusions'),
            for (final row in clientExclusions)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  foods[row.relationship.alternativeFoodId]?.name ??
                      'Unavailable food',
                ),
                subtitle: Text(
                  [
                    approvalStatus(row),
                    if (row.relationship.exchangeListId == null)
                      'Across this client’s plan'
                    else
                      memberships[row.relationship.exchangeListId]?.name ??
                          'Unavailable list',
                  ].join(' · '),
                ),
                trailing: isActiveApproval(row)
                    ? PopupMenuButton<String>(
                        tooltip: 'Client exclusion actions',
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'remove',
                            child: Text('Remove exclusion'),
                          ),
                        ],
                        onSelected: (_) => showApprovalSettings(
                          context,
                          ref,
                          change: approvalChangeFor(row),
                          client: client,
                          revoke: true,
                          alternative:
                              foods[row.relationship.alternativeFoodId],
                          list: memberships[row.relationship.exchangeListId],
                        ),
                      )
                    : null,
              ),
          ],
        ],
      ],
    );
  }

  String _groupSummary(AlternativeGroup group) {
    final approvals = group.records
        .where(
          (row) =>
              row.relationship.kind ==
                  FoodAlternativeApprovalKind.foodApproval &&
              matchesApprovalFilter(row, ApprovalFilter.approved),
        )
        .length;
    final blocks = group.records
        .where(
          (row) =>
              row.relationship.kind ==
                  FoodAlternativeApprovalKind.foodPairExclusion &&
              matchesApprovalFilter(row, ApprovalFilter.blocked),
        )
        .length;
    return [
      if (approvals > 0)
        '$approvals direct ${approvals == 1 ? 'approval' : 'approvals'}',
      if (blocks > 0) '$blocks blocked',
      if (group.records.any(
        (row) =>
            row.relationship.kind ==
            FoodAlternativeApprovalKind.exchangeListApproval,
      ))
        'Exchange list settings',
      if (approvals == 0 &&
          blocks == 0 &&
          group.records.every(
            (row) =>
                row.relationship.kind !=
                FoodAlternativeApprovalKind.exchangeListApproval,
          ))
        'Previous or unavailable settings',
    ].join(' · ');
  }

  String _filterLabel(ApprovalFilter filter) => switch (filter) {
    ApprovalFilter.all => 'All',
    ApprovalFilter.approved => 'Approved',
    ApprovalFilter.blocked => 'Blocked',
    ApprovalFilter.revoked => 'Revoked',
    ApprovalFilter.unavailable => 'Unavailable',
  };
}
