import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../../model/authorization/assigned_client.dart';
import '../../model/nutrition/exchange_list.dart';
import '../../model/nutrition/food_alternative_approval.dart';
import '../../model/nutrition/food_catalogue_item.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/nutrition/food_alternative_approval_repository.dart';
import '../../repo/nutrition/food_catalogue_repository.dart';
import '../authorization/authorization_refresh.dart';
import 'exchange_lists.dart';

typedef AlternativeClient = ({String id, String? name});

final alternativesCatalogueProvider = FutureProvider.autoDispose((ref) async {
  ref.watch(authorizationEpochProvider);
  final foods = await ref.watch(foodCatalogueRepositoryProvider).search('');
  return {for (final food in foods) food.id: food};
}, retry: (_, _) => null);

typedef ApprovalScope = ({String? clientId, FoodAlternativeApprovalKind? kind});

final approvalConfigurationProvider = FutureProvider.autoDispose
    .family<List<FoodAlternativeApproval>, ApprovalScope>((ref, scope) async {
      ref.watch(authorizationEpochProvider);
      final repository = ref.watch(foodAlternativeApprovalRepositoryProvider);
      final entries = <String, FoodAlternativeApproval>{};
      String? cursor;
      do {
        final page = await repository.list(
          clientId: scope.clientId,
          kind: scope.kind,
          includeInactive: true,
          after: cursor,
        );
        if (!ref.mounted) return const [];
        for (final entry in page.entries) {
          entries[entry.id] = entry;
        }
        if (page.nextCursor != null && page.nextCursor == cursor) {
          throw const AuthorizationFailure('Could not read the next page.');
        }
        cursor = page.nextCursor;
      } while (cursor != null);
      return entries.values.toList(growable: false);
    }, retry: (_, _) => null);

const exchangeApprovalScope = (
  clientId: null,
  kind: FoodAlternativeApprovalKind.exchangeListApproval,
);
const generalApprovalScope = (clientId: null, kind: null);

final exchangeApprovalIndexProvider = FutureProvider.autoDispose((ref) async {
  final records = await ref.watch(
    approvalConfigurationProvider(exchangeApprovalScope).future,
  );
  return {for (final row in records) row.relationship.exchangeListId!: row};
}, retry: (_, _) => null);

final alternativeExchangeListsProvider = FutureProvider.autoDispose((
  ref,
) async {
  final active = ref.watch(
    exchangeListsProvider((status: ExchangeListStatus.active, group: null))
        .future,
  );
  final archived = ref.watch(
    exchangeListsProvider((status: ExchangeListStatus.archived, group: null))
        .future,
  );
  final collections = await Future.wait([active, archived]);
  return {
    for (final collection in collections)
      for (final list in collection.lists) list.id: list,
  };
}, retry: (_, _) => null);

enum ApprovalFilter { all, approved, blocked, revoked, unavailable }

bool isActiveApproval(FoodAlternativeApproval approval) =>
    approval.status == FoodAlternativeApprovalStatus.active;

bool isAvailableApproval(FoodAlternativeApproval approval) =>
    approval.referencesAvailable != false &&
    approval.exchangeListStatus != ApprovalExchangeListStatus.unavailable &&
    (approval.relationship.kind !=
            FoodAlternativeApprovalKind.exchangeListApproval ||
        approval.exchangeListStatus != ApprovalExchangeListStatus.archived);

bool matchesApprovalFilter(
  FoodAlternativeApproval row,
  ApprovalFilter filter,
) => switch (filter) {
  ApprovalFilter.all => true,
  ApprovalFilter.approved =>
    isActiveApproval(row) &&
        isAvailableApproval(row) &&
        row.relationship.kind.supportsAudience,
  ApprovalFilter.blocked =>
    isActiveApproval(row) &&
        isAvailableApproval(row) &&
        !row.relationship.kind.supportsAudience,
  ApprovalFilter.revoked => !isActiveApproval(row),
  ApprovalFilter.unavailable => !isAvailableApproval(row),
};

typedef AlternativeGroup = ({
  String foodId,
  List<String> alternativeIds,
  List<FoodAlternativeApproval> records,
});

List<AlternativeGroup> groupApprovalFoods({
  required Iterable<FoodAlternativeApproval> records,
  required Map<String, FoodCatalogueItem> catalogue,
  required Map<String, ExchangeList> lists,
  required String query,
  required ApprovalFilter filter,
}) {
  final groups = <String, List<FoodAlternativeApproval>>{};
  final alternatives = <String, Set<String>>{};
  final search = query.trim().toLowerCase();
  bool matches(String id) =>
      (catalogue[id]?.name ?? '').toLowerCase().contains(search);
  void add(
    String original,
    Iterable<String> candidateIds,
    FoodAlternativeApproval row,
  ) {
    final ids = candidateIds.toList();
    if (search.isNotEmpty && !matches(original) && !ids.any(matches)) return;
    groups.putIfAbsent(original, () => []).add(row);
    alternatives.putIfAbsent(original, () => {}).addAll(ids);
  }

  for (final row in records.where(
    (row) => matchesApprovalFilter(row, filter),
  )) {
    final relation = row.relationship;
    if (relation.originalFoodId case final original?) {
      add(original, [?relation.alternativeFoodId], row);
    } else if (relation.kind ==
            FoodAlternativeApprovalKind.exchangeListApproval &&
        lists[relation.exchangeListId] != null) {
      final list = lists[relation.exchangeListId]!;
      final ids = list.alternatives.map((item) => item.food.foodId).toSet();
      for (final original in ids) {
        add(original, ids.where((id) => id != original), row);
      }
    }
  }
  return [
    for (final id in groups.keys)
      (
        foodId: id,
        alternativeIds: alternatives[id]!.toList(),
        records: groups[id]!,
      ),
  ]..sort(
    (a, b) => (catalogue[a.foodId]?.name ?? '').toLowerCase().compareTo(
      (catalogue[b.foodId]?.name ?? '').toLowerCase(),
    ),
  );
}

class AlternativeFoodRecords {
  AlternativeFoodRecords({
    required this.foodId,
    required Iterable<FoodAlternativeApproval> general,
    required Iterable<FoodAlternativeApproval> personal,
    required Map<String, ExchangeList> lists,
  }) : matchingLists = lists.values
           .where((list) => list.containsFood(foodId))
           .toList() {
    final matchingIds = matchingLists.map((list) => list.id).toSet();
    final all = [...general, ...personal];
    for (final row in all) {
      final relation = row.relationship;
      final original = relation.originalFoodId;
      final listId = relation.exchangeListId;
      if (relation.kind == FoodAlternativeApprovalKind.exchangeListApproval) {
        if (!matchingIds.contains(listId)) continue;
        for (final item in lists[listId]!.alternativesFor(foodId)) {
          byAlternative.putIfAbsent(item.food.foodId, () => []).add(row);
        }
      } else if ((original == foodId ||
              (original == null &&
                  relation.kind ==
                      FoodAlternativeApprovalKind.clientExclusion)) &&
          (listId == null ||
              matchingIds.contains(listId) ||
              original == foodId && !isAvailableApproval(row))) {
        byAlternative
            .putIfAbsent(relation.alternativeFoodId!, () => [])
            .add(row);
      }
    }
  }

  final String foodId;
  final List<ExchangeList> matchingLists;
  final byAlternative = <String, List<FoodAlternativeApproval>>{};
}

typedef EligibilityQuery = ({String clientId, String foodId});

final alternativeEligibilityProvider = FutureProvider.autoDispose
    .family<Map<String, FoodAlternativeClientDecision>, EligibilityQuery>((
      ref,
      query,
    ) async {
      final repo = ref.watch(foodAlternativeApprovalRepositoryProvider);
      final general = ref.watch(
        approvalConfigurationProvider(generalApprovalScope).future,
      );
      final personal = ref.watch(
        approvalConfigurationProvider((clientId: query.clientId, kind: null))
            .future,
      );
      final lists = ref.watch(alternativeExchangeListsProvider.future);
      final records = await Future.wait([general, personal]);
      final exchangeLists = await lists;
      if (!ref.mounted) return const {};
      final ids = AlternativeFoodRecords(
        foodId: query.foodId,
        general: records.first,
        personal: records.last,
        lists: exchangeLists,
      ).byAlternative.keys.where((id) => id != query.foodId).toList();
      final result = <String, FoodAlternativeClientDecision>{};
      for (var start = 0; start < ids.length; start += 50) {
        final end = (start + 50).clamp(0, ids.length);
        final batch = ids.sublist(start, end);
        final decisions = await repo.clientEligibility(
          clientId: query.clientId,
          originalFoodId: query.foodId,
          alternativeFoodIds: batch,
        );
        if (!ref.mounted) return const {};
        final indexed = {
          for (final row in decisions) row.alternativeFoodId: row,
        };
        if (indexed.length != batch.length ||
            !batch.every(indexed.containsKey)) {
          throw const AuthorizationFailure(
            'Could not read client approval eligibility.',
          );
        }
        result.addAll(indexed);
      }
      return result;
    }, retry: (_, _) => null);

typedef ApprovalChange = ({
  FoodAlternativeApprovalKind kind,
  String? originalFoodId,
  String? alternativeFoodId,
  String? exchangeListId,
  String? clientId,
});

ApprovalChange approvalChangeFor(FoodAlternativeApproval row) => (
  kind: row.relationship.kind,
  originalFoodId: row.relationship.originalFoodId,
  alternativeFoodId: row.relationship.alternativeFoodId,
  exchangeListId: row.relationship.exchangeListId,
  clientId: row.relationship.clientId,
);

final approvalChangesProvider = Provider.autoDispose(
  (ref) => ApprovalChanges(ref),
);

class ApprovalChanges {
  ApprovalChanges(this._ref);
  final Ref _ref;

  Future<void> save(
    ApprovalChange change, {
    FoodAlternativeApproval? saved,
    FoodAlternativeAudience? audience,
    List<String> reselected = const [],
    String? reason,
    bool revoke = false,
  }) async {
    final repository = _ref.read(foodAlternativeApprovalRepositoryProvider);
    final revision = saved?.revision ?? 0;
    try {
      await switch (change.kind) {
        FoodAlternativeApprovalKind.foodApproval =>
          revoke
              ? repository.revokeFoodApproval(saved!, reason: reason)
              : repository.approveFoodAlternative(
                  originalFoodId: change.originalFoodId!,
                  alternativeFoodId: change.alternativeFoodId!,
                  revision: revision,
                  reason: reason,
                  audience: audience,
                  reselectedClientIds: reselected,
                ),
        FoodAlternativeApprovalKind.exchangeListApproval =>
          revoke
              ? repository.revokeExchangeListApproval(saved!, reason: reason)
              : repository.approveExchangeList(
                  exchangeListId: change.exchangeListId!,
                  revision: revision,
                  reason: reason,
                  audience: audience,
                  reselectedClientIds: reselected,
                ),
        FoodAlternativeApprovalKind.foodPairExclusion =>
          revoke
              ? repository.removeFoodPairExclusion(saved!, reason: reason)
              : repository.excludeFoodPair(
                  originalFoodId: change.originalFoodId!,
                  alternativeFoodId: change.alternativeFoodId!,
                  revision: revision,
                  reason: reason,
                ),
        FoodAlternativeApprovalKind.clientExclusion =>
          revoke
              ? repository.removeClientExclusion(saved!, reason: reason)
              : repository.excludeClientAlternative(
                  clientId: change.clientId!,
                  alternativeFoodId: change.alternativeFoodId!,
                  originalFoodId: change.originalFoodId,
                  exchangeListId: change.exchangeListId,
                  revision: revision,
                  reason: reason,
                ),
      };
    } on AuthorizationRequestFailure catch (error) {
      if (_ref.mounted && (error.statusCode == 409 || error.isAccessDenied)) {
        refresh(change);
        _ref.invalidate(alternativeClientDirectoryProvider);
        if (error.isAccessDenied && change.clientId != null) {
          _ref
              .read(alternativeClientAccessProvider.notifier)
              .deny(change.clientId!);
        }
      }
      rethrow;
    }
    if (_ref.mounted) refresh(change);
  }

  void refresh(ApprovalChange change) {
    final clientId = change.clientId;
    _ref.invalidate(
      approvalConfigurationProvider((clientId: clientId, kind: null)),
    );
    if (change.kind == FoodAlternativeApprovalKind.exchangeListApproval) {
      _ref.invalidate(approvalConfigurationProvider(exchangeApprovalScope));
    }
    _ref.read(approvalHistoryRevisionProvider.notifier).refresh();
  }
}

final approvalHistoryRevisionProvider =
    NotifierProvider<AuthorizationRefresh, int>(AuthorizationRefresh.new);

bool alternativeAccessDenied(Object? error) =>
    error is AuthorizationRequestFailure && error.isAccessDenied;

final alternativeClientAccessProvider =
    NotifierProvider<AlternativeClientAccess, Set<String>>(
      AlternativeClientAccess.new,
    );

class AlternativeClientAccess extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(authorizationEpochProvider);
    return {};
  }

  void deny(String id) {
    if (state.contains(id)) return;
    state = {...state, id};
    ref.invalidate(alternativeClientDirectoryProvider);
  }

  void allow(String id) => state = {...state}..remove(id);
}

typedef AlternativeClientDirectoryPage = ({
  List<AssignedClient> clients,
  String? nextCursor,
  bool loadingMore,
  Object? moreError,
});

final alternativeClientDirectoryProvider = AsyncNotifierProvider.autoDispose
    .family<AlternativeClientDirectory, AlternativeClientDirectoryPage, String>(
      AlternativeClientDirectory.new,
      retry: (_, _) => null,
    );

class AlternativeClientDirectory
    extends AsyncNotifier<AlternativeClientDirectoryPage> {
  AlternativeClientDirectory(this.search);
  final String search;
  int _generation = 0;

  @override
  Future<AlternativeClientDirectoryPage> build() async {
    _generation++;
    ref.watch(authorizationEpochProvider);
    final page = await ref
        .watch(authorizationRepositoryProvider)
        .assignedClients(search: search);
    return (
      clients: page.clients,
      nextCursor: page.nextCursor,
      loadingMore: false,
      moreError: null,
    );
  }

  Future<void> loadMore() async {
    final page = state.asData?.value;
    final cursor = page?.nextCursor;
    if (page == null || cursor == null || page.loadingMore) return;
    final generation = _generation;
    state = AsyncData((
      clients: page.clients,
      nextCursor: cursor,
      loadingMore: true,
      moreError: null,
    ));
    try {
      final next = await ref
          .read(authorizationRepositoryProvider)
          .assignedClients(search: search, after: cursor);
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData((
        clients: {
          for (final client in [...page.clients, ...next.clients])
            client.id: client,
        }.values.toList(),
        nextCursor: next.nextCursor,
        loadingMore: false,
        moreError: null,
      ));
    } catch (error, stack) {
      if (!ref.mounted || generation != _generation) return;
      if (alternativeAccessDenied(error)) {
        state = const AsyncData((
          clients: [],
          nextCursor: null,
          loadingMore: false,
          moreError: null,
        ));
        state = AsyncError(error, stack);
      } else {
        state = AsyncData((
          clients: page.clients,
          nextCursor: cursor,
          loadingMore: false,
          moreError: error,
        ));
      }
    }
  }
}

/// Pending audience choices are independent of the directory's current page.
class ApprovalAudienceDraft {
  ApprovalAudienceDraft(
    FoodAlternativeApproval? saved,
    AlternativeClient? client,
  ) : original = saved?.audience ?? FoodAlternativeAudience.allClients,
      _existing = saved != null,
      mode = saved != null
          ? saved.audienceMode!
          : client == null
          ? FoodAlternativeAudienceMode.allClients
          : FoodAlternativeAudienceMode.selectedOnly,
      selected = {
        if (saved == null && client != null) client.id,
        ...?saved?.audience?.clientIds,
      };

  final FoodAlternativeAudience original;
  final bool _existing;
  FoodAlternativeAudienceMode mode;
  final Set<String> selected;
  final Set<String> reselected = {};
  bool replacingObsolete = false;

  bool get changed =>
      mode != original.mode ||
      selected.length != original.clientIds.length ||
      !selected.containsAll(original.clientIds) ||
      replacingObsolete ||
      reselected.isNotEmpty;

  bool get valid =>
      mode == FoodAlternativeAudienceMode.allClients ||
      selected.isNotEmpty ||
      (_existing && !changed);

  bool get requiresObsoleteReview =>
      changed && original.obsoleteCount > 0 && !replacingObsolete;

  FoodAlternativeAudience? get payload =>
      changed ? FoodAlternativeAudience(mode: mode, clientIds: selected) : null;

  void chooseMode(FoodAlternativeAudienceMode value) {
    if (mode == value) return;
    mode = value;
    selected.clear();
    reselected.clear();
  }

  bool toggle(String id, bool checked) {
    if (!checked) {
      selected.remove(id);
      reselected.remove(id);
      return true;
    }
    if (selected.length >= FoodAlternativeAudience.maxClients) return false;
    selected.add(id);
    if (mode == FoodAlternativeAudienceMode.selectedOnly) reselected.add(id);
    return true;
  }
}
