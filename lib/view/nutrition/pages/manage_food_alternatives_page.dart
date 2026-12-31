import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/nutrition/exchange_list.dart';
import '../../../model/nutrition/food_alternative_approval.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../viewmodel/nutrition/food_alternative_history.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/alternatives/alternative_controls.dart';
import '../widgets/alternatives/approval_settings_sheet.dart';
import '../widgets/food_catalogue_picker.dart';

enum AlternativeTab { lists, approvals, history }

typedef AlternativeDestination = ({
  AlternativeTab tab,
  AlternativeClient? client,
  ApprovalHistoryFilters filters,
});

void openApprovalHistory(
  BuildContext context, {
  AlternativeClient? client,
  String? foodId,
  String? exchangeListId,
}) => context.push(
  AppRoutes.dietitianExchangeLists,
  extra: (
    tab: AlternativeTab.history,
    client: client,
    filters: (
      foodId: foodId,
      exchangeListId: exchangeListId,
      action: null as FoodAlternativeApprovalAction?,
      eventType: null as FoodAlternativeClientHistoryEventType?,
      from: null as String?,
      through: null as String?,
    ),
  ),
);

Future<void> openFoodAlternativeManagement(
  BuildContext context, {
  required String foodId,
  FoodCatalogueItem? food,
  AlternativeClient? client,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final startingSession = container.read(routeSessionProvider);
  final owner =
      startingSession.asData?.value?.uid ??
      (await container
              .read(routeSessionProvider.future)
              .catchError((Object _) => null))
          ?.uid;
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => RouteAccessGate(
        requiredPermission: 'manage_exchange_lists',
        builder: (context) => Consumer(
          builder: (context, ref, _) {
            final session = ref.watch(routeSessionProvider).asData?.value;
            if (owner == null || session?.uid != owner) {
              return const Scaffold(
                appBar: FitAppBar(title: 'Manage alternatives'),
                body: FitErrorState.noAccess(),
              );
            }
            return ManageFoodAlternativesPage(
              foodId: foodId,
              food: food,
              client: client,
            );
          },
        ),
      ),
    ),
  );
}

class ManageFoodAlternativesPage extends ConsumerStatefulWidget {
  const ManageFoodAlternativesPage({
    required this.foodId,
    this.food,
    this.client,
    super.key,
  });

  final String foodId;
  final FoodCatalogueItem? food;
  final AlternativeClient? client;

  @override
  ConsumerState<ManageFoodAlternativesPage> createState() =>
      _ManageFoodAlternativesPageState();
}

class _ManageFoodAlternativesPageState
    extends ConsumerState<ManageFoodAlternativesPage> {
  late AlternativeClient? _client = widget.client;
  bool _choosing = false;

  Future<void> _pick(
    FoodAlternativeApprovalKind kind,
    FoodCatalogueItem original,
  ) async {
    if (_choosing) return;
    setState(() => _choosing = true);
    final client = _client;
    try {
      final alternative = await pickAlternativeCatalogueFood(
        context,
        excludedFoodId: original.id,
        initialFoods: ref
            .read(alternativesCatalogueProvider)
            .asData
            ?.value
            .values,
      );
      if (!mounted || alternative == null || client?.id != _client?.id) return;
      showPairSettings(
        context,
        ref,
        kind: kind,
        originalId: original.id,
        alternativeId: alternative.id,
        original: original,
        alternative: alternative,
        client: client,
        lists: ref.read(alternativeExchangeListsProvider).asData?.value ?? {},
      );
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(approvalConfigurationProvider(generalApprovalScope));
    ref.invalidate(alternativesCatalogueProvider);
    ref.invalidate(exchangeListsProvider);
    if (_client case final client?) {
      ref.invalidate(
        approvalConfigurationProvider((clientId: client.id, kind: null)),
      );
    }
    try {
      await ref.read(
        approvalConfigurationProvider(generalApprovalScope).future,
      );
    } catch (_) {
      // The page presents the failure.
    }
  }

  @override
  Widget build(BuildContext context) {
    void setClient(AlternativeClient? client) =>
        setState(() => _client = client);
    watchAlternativeClient(ref, context, _client, setClient);
    final client = _client;
    final general = ref.watch(
      approvalConfigurationProvider(generalApprovalScope),
    );
    final catalogue = ref.watch(alternativesCatalogueProvider);
    final lists = ref.watch(alternativeExchangeListsProvider);
    final personalProvider = approvalConfigurationProvider((
      clientId: client?.id,
      kind: null,
    ));
    final eligibilityProvider = client == null
        ? null
        : alternativeEligibilityProvider((
            clientId: client.id,
            foodId: widget.foodId,
          ));
    if (client != null) {
      listenForClientDenial(ref, personalProvider, client.id);
      listenForClientDenial(ref, eligibilityProvider!, client.id);
    }
    final personal = client == null ? null : ref.watch(personalProvider);
    final eligibility = eligibilityProvider == null
        ? null
        : ref.watch(eligibilityProvider);
    final food =
        catalogue.value?[widget.foodId] ??
        (catalogue.isLoading ? widget.food : null);
    final error =
        general.error ?? catalogue.error ?? lists.error ?? personal?.error;
    final pending =
        general.value == null ||
        catalogue.value == null ||
        lists.value == null ||
        (client != null && personal?.value == null);
    final records = pending || error != null
        ? null
        : AlternativeFoodRecords(
            foodId: widget.foodId,
            general: general.value!,
            personal: personal?.value ?? const [],
            lists: lists.value!,
          );
    return Scaffold(
      appBar: FitAppBar(
        title: 'Manage alternatives',
        actions: [
          if (food != null && records != null)
            PopupMenuButton<FoodAlternativeApprovalKind>(
              tooltip: 'More food actions',
              onSelected: (kind) => _pick(kind, food),
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: FoodAlternativeApprovalKind.foodPairExclusion,
                  child: Text('Block a food'),
                ),
                if (client != null)
                  const PopupMenuItem(
                    value: FoodAlternativeApprovalKind.clientExclusion,
                    child: Text('Exclude a food for this client'),
                  ),
              ],
            ),
        ],
      ),
      body: FitPageList(
        onRefresh: _refresh,
        children: [
          if (food != null) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconBadge(
                icon: alternativeFoodIcon(
                  records?.matchingLists.firstOrNull?.foodGroup,
                ),
                tone: FitTone.brand,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            StandardFoodDetails(foods: [food]),
          ] else if (catalogue.hasValue)
            const FitNotice(
              title: 'Food unavailable',
              message: 'You can review and remove its existing settings.',
              tone: FitTone.warning,
            ),
          const SizedBox(height: AppSpacing.md),
          AlternativeViewingFor(client: client, onChanged: setClient),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              if (food != null)
                FilledButton.icon(
                  onPressed: records == null || _choosing
                      ? null
                      : () => _pick(
                          FoodAlternativeApprovalKind.foodApproval,
                          food,
                        ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add alternative'),
                ),
              TextButton.icon(
                onPressed: () => openApprovalHistory(
                  context,
                  client: client,
                  foodId: widget.foodId,
                ),
                icon: const Icon(Icons.history_rounded),
                label: const Text('View history'),
              ),
            ],
          ),
          if (error != null)
            FitErrorState(
              title: 'Alternatives unavailable',
              message: approvalError(error),
              onRetry: _refresh,
            )
          else if (records == null)
            const FitLoadingState(label: 'Loading alternatives…')
          else ...[
            if (client != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Text(
                  'Approval availability for ${client.name ?? 'the selected client'}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            if (eligibility?.isLoading == true)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: AlternativeProgress(
                  label: 'Checking approval availability',
                ),
              ),
            if (eligibility?.hasError == true)
              FitInlineError(
                message:
                    'Could not check approval availability for this client.',
                onRetry: () => ref.invalidate(eligibilityProvider!),
              ),
            _AlternativeRows(
              originalId: widget.foodId,
              records: records,
              food: food,
              client: client,
              catalogue: catalogue.value!,
              lists: lists.value!,
              decisions: eligibility?.asData?.value ?? const {},
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> showPairSettings(
  BuildContext context,
  WidgetRef ref, {
  required FoodAlternativeApprovalKind kind,
  required String originalId,
  required String alternativeId,
  FoodCatalogueItem? original,
  FoodCatalogueItem? alternative,
  AlternativeClient? client,
  Map<String, ExchangeList> lists = const {},
  FoodAlternativeApproval? existing,
  bool revoke = false,
}) => showApprovalSettings(
  context,
  ref,
  change: existing == null
      ? (
          kind: kind,
          originalFoodId: originalId,
          alternativeFoodId: alternativeId,
          exchangeListId: null,
          clientId: kind == FoodAlternativeApprovalKind.clientExclusion
              ? client?.id
              : null,
        )
      : approvalChangeFor(existing),
  client: client,
  original: original,
  alternative: alternative,
  originalLabel: original?.name ?? 'Unavailable food',
  alternativeLabel: alternative?.name ?? 'Unavailable alternative',
  list: lists[existing?.relationship.exchangeListId],
  exclusionLists: [
    for (final list in lists.values)
      if (list.containsFood(originalId) && list.containsFood(alternativeId))
        list,
  ],
  revoke: revoke,
);

typedef _RowAction = ({
  FoodAlternativeApprovalKind kind,
  FoodAlternativeApproval? record,
  bool revoke,
});

class _AlternativeRows extends ConsumerWidget {
  const _AlternativeRows({
    required this.originalId,
    required this.records,
    required this.food,
    required this.client,
    required this.catalogue,
    required this.lists,
    required this.decisions,
  });
  final String originalId;
  final AlternativeFoodRecords records;
  final FoodCatalogueItem? food;
  final AlternativeClient? client;
  final Map<String, FoodCatalogueItem> catalogue;
  final Map<String, ExchangeList> lists;
  final Map<String, FoodAlternativeClientDecision> decisions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final approved = <Widget>[];
    final blocked = <Widget>[];
    final previous = <Widget>[];
    final ids = records.byAlternative.keys.toList()
      ..sort(
        (a, b) =>
            (catalogue[a]?.name ?? '').compareTo(catalogue[b]?.name ?? ''),
      );
    for (final id in ids) {
      final entries = records.byAlternative[id]!;
      final alternative = catalogue[id];
      final active = entries.where(isActiveApproval).toList();
      final decision = decisions[id];
      final section = switch (decision) {
        FoodAlternativeClientDecision(approved: true) => approved,
        FoodAlternativeClientDecision(
          reason: FoodAlternativeDecisionReason.clientExclusion ||
              FoodAlternativeDecisionReason.foodPairExclusion ||
              FoodAlternativeDecisionReason.audienceRestricted,
        ) =>
          blocked,
        FoodAlternativeClientDecision() => previous,
        null
            when active.any(
              (row) =>
                  !row.relationship.kind.supportsAudience &&
                  isAvailableApproval(row),
            ) =>
          blocked,
        null
            when active.any(
              (row) =>
                  row.relationship.kind.supportsAudience &&
                  isAvailableApproval(row),
            ) =>
          approved,
        null => previous,
      };
      section.add(_row(context, ref, alternative, id, entries, decision));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (approved.isEmpty && blocked.isEmpty && previous.isEmpty)
          const FitEmptyState(
            title: 'No approved alternatives',
            icon: Icons.swap_horiz_rounded,
            message: 'Add an alternative or approve an eligible exchange list.',
          )
        else if (approved.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          const SectionHeader(title: 'Approved alternatives'),
          ...approved,
        ],
        if (blocked.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          SectionHeader(
            title: client == null
                ? 'Blocked alternatives'
                : 'Restricted alternatives',
          ),
          ...blocked,
        ],
        if (previous.isNotEmpty)
          ExpansionTile(
            expansionAnimationStyle: alternativeExpansionStyle(context),
            tilePadding: EdgeInsets.zero,
            title: const Text('Previous approvals and unavailable settings'),
            children: previous,
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    WidgetRef ref,
    FoodCatalogueItem? alternative,
    String id,
    List<FoodAlternativeApproval> entries,
    FoodAlternativeClientDecision? decision,
  ) {
    final active = entries.where(isActiveApproval).toList();
    final direct = entries
        .where(
          (row) =>
              row.relationship.kind == FoodAlternativeApprovalKind.foodApproval,
        )
        .firstOrNull;
    final pair = entries
        .where(
          (row) =>
              row.relationship.kind ==
              FoodAlternativeApprovalKind.foodPairExclusion,
        )
        .firstOrNull;
    final pairActive = pair != null && isActiveApproval(pair);
    final exclusions = active.where(
      (row) =>
          row.relationship.kind == FoodAlternativeApprovalKind.clientExclusion,
    );
    final sources = active
        .where((row) => row.relationship.kind.supportsAudience)
        .toList();
    final current = active.isEmpty
        ? entries.first
        : active.firstWhere(
            (row) => !row.relationship.kind.supportsAudience,
            orElse: () => sources.first,
          );
    final label = alternative?.name ?? 'Unavailable alternative';
    final status = decision != null
        ? decisionLabel(decision)
        : client != null
        ? 'Configured · ${approvalStatus(current)}'
        : approvalStatus(current);
    final sourceDescription = decision?.approved == true
        ? switch ((
            decision!.individualApprovalId != null,
            decision.exchangeListIds.length,
          )) {
            (true, 0) => 'Approved individually',
            (false, 1) =>
              lists[decision.exchangeListIds.single]?.name ?? 'Exchange list',
            _ => 'Multiple approval sources',
          }
        : sources.length > 1
        ? 'Multiple configured sources'
        : sources.firstOrNull?.relationship.kind ==
              FoodAlternativeApprovalKind.exchangeListApproval
        ? lists[sources.first.relationship.exchangeListId]?.name ??
              'Exchange list'
        : sources.isNotEmpty
        ? 'Individual approval'
        : null;
    final canActivate = food != null && alternative != null;
    return Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: Text([status, ?sourceDescription].join('\n')),
          onTap: () => showAlternativeSheet<void>(
            context,
            ref,
            (context) => FitSheetBody(
              title: label,
              children: [
                Text(status),
                if (alternative != null) Text(standardPortion(alternative)),
                const SizedBox(height: AppSpacing.sm),
                for (final record in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_sourceLabel(record)),
                    subtitle: Text(approvalStatus(record)),
                  ),
              ],
            ),
            clientId: client?.id,
          ),
          trailing: PopupMenuButton<_RowAction>(
            tooltip: 'Actions for $label',
            onSelected: (action) {
              final record = action.record;
              if (action.kind ==
                      FoodAlternativeApprovalKind.exchangeListApproval &&
                  record != null) {
                final list = lists[record.relationship.exchangeListId];
                if (list != null) {
                  showApprovalSettings(
                    context,
                    ref,
                    change: approvalChangeFor(record),
                    list: list,
                    client: client,
                    revoke: action.revoke,
                  );
                }
              } else {
                showPairSettings(
                  context,
                  ref,
                  kind: action.kind,
                  originalId: originalId,
                  alternativeId: id,
                  original:
                      catalogue[record?.relationship.originalFoodId] ?? food,
                  alternative: alternative,
                  client: client,
                  lists: lists,
                  existing: record,
                  revoke: action.revoke,
                );
              }
            },
            itemBuilder: (_) => [
              if (canActivate &&
                  (direct == null || isAvailableApproval(direct)))
                PopupMenuItem(
                  value: (
                    kind: FoodAlternativeApprovalKind.foodApproval,
                    record: direct,
                    revoke: false,
                  ),
                  child: Text(
                    direct == null
                        ? 'Approve individually'
                        : isActiveApproval(direct)
                        ? 'Edit approved clients'
                        : 'Reactivate approval',
                  ),
                ),
              if (direct != null && isActiveApproval(direct))
                PopupMenuItem(
                  value: (
                    kind: FoodAlternativeApprovalKind.foodApproval,
                    record: direct,
                    revoke: true,
                  ),
                  child: const Text('Revoke individual approval'),
                ),
              for (final source in entries.where(
                (row) =>
                    row.relationship.kind ==
                    FoodAlternativeApprovalKind.exchangeListApproval,
              ))
                if (lists[source.relationship.exchangeListId]
                    case final list?) ...[
                  if (!list.isArchived && isAvailableApproval(source))
                    PopupMenuItem(
                      value: (
                        kind: source.relationship.kind,
                        record: source,
                        revoke: false,
                      ),
                      child: Text('Manage ${list.name} approval'),
                    ),
                  if (isActiveApproval(source))
                    PopupMenuItem(
                      value: (
                        kind: source.relationship.kind,
                        record: source,
                        revoke: true,
                      ),
                      child: Text('Revoke ${list.name} approval'),
                    ),
                ],
              if (pairActive ||
                  canActivate && (pair == null || isAvailableApproval(pair)))
                PopupMenuItem(
                  value: (
                    kind: FoodAlternativeApprovalKind.foodPairExclusion,
                    record: pair,
                    revoke: pairActive,
                  ),
                  child: Text(
                    pairActive ? 'Remove block' : 'Block alternative',
                  ),
                ),
              if (client != null && canActivate)
                const PopupMenuItem(
                  value: (
                    kind: FoodAlternativeApprovalKind.clientExclusion,
                    record: null,
                    revoke: false,
                  ),
                  child: Text('Exclude for this client'),
                ),
              for (final exclusion in exclusions)
                PopupMenuItem(
                  value: (
                    kind: exclusion.relationship.kind,
                    record: exclusion,
                    revoke: true,
                  ),
                  child: Text('Remove exclusion · ${_sourceLabel(exclusion)}'),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }

  String _sourceLabel(FoodAlternativeApproval row) {
    final relation = row.relationship;
    return switch (relation.kind) {
      FoodAlternativeApprovalKind.foodApproval => 'Individual approval',
      FoodAlternativeApprovalKind.foodPairExclusion =>
        'Directional food-pair block',
      FoodAlternativeApprovalKind.exchangeListApproval =>
        lists[relation.exchangeListId]?.name ?? 'Unavailable exchange list',
      FoodAlternativeApprovalKind.clientExclusion => switch ((
        relation.originalFoodId,
        relation.exchangeListId,
      )) {
        (null, null) => 'Across the client’s plan',
        (_, null) => 'For this original food',
        (null, _) =>
          lists[relation.exchangeListId]?.name ?? 'Unavailable exchange list',
        (_, _) =>
          'This food in ${lists[relation.exchangeListId]?.name ?? 'an unavailable list'}',
      },
    };
  }
}
