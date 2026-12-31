import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../../model/nutrition/food_alternative_approval.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/nutrition/food_alternative_approval_repository.dart';
import '../authorization/authorization_refresh.dart';
import 'food_alternatives.dart';

typedef ApprovalHistoryFilters = ({
  String? foodId,
  String? exchangeListId,
  FoodAlternativeApprovalAction? action,
  FoodAlternativeClientHistoryEventType? eventType,
  String? from,
  String? through,
});

const ApprovalHistoryFilters emptyApprovalHistoryFilters = (
  foodId: null,
  exchangeListId: null,
  action: null,
  eventType: null,
  from: null,
  through: null,
);

typedef ApprovalHistoryQuery = ({
  String? clientId,
  bool includeGeneral,
  ApprovalHistoryFilters filters,
});

typedef ApprovalTimeline = ({
  List<ApprovalHistoryItem> entries,
  String? next,
  bool loadingMore,
  Object? pageError,
});

const ApprovalTimeline _emptyTimeline = (
  entries: [],
  next: null,
  loadingMore: false,
  pageError: null,
);

class ApprovalHistoryItem {
  const ApprovalHistoryItem.general(FoodAlternativeApprovalHistoryEntry entry)
    : general = entry,
      client = null;
  const ApprovalHistoryItem.client(FoodAlternativeClientHistoryEntry entry)
    : client = entry,
      general = null;
  final FoodAlternativeApprovalHistoryEntry? general;
  final FoodAlternativeClientHistoryEntry? client;

  String get id => general?.id ?? client!.id;
  DateTime get time => general?.occurredAt ?? client!.occurredAt;
  FoodAlternativeRelationship get relationship =>
      general?.relationship ?? client!.relationship;
  FoodAlternativeApprovalAction get action => general?.action ?? client!.action;
}

final approvalTimelineProvider = AsyncNotifierProvider.autoDispose
    .family<ApprovalTimelineController, ApprovalTimeline, ApprovalHistoryQuery>(
      ApprovalTimelineController.new,
      retry: (_, _) => null,
    );

class ApprovalTimelineController extends AsyncNotifier<ApprovalTimeline> {
  ApprovalTimelineController(this.query);
  final ApprovalHistoryQuery query;
  int _generation = 0;

  @override
  Future<ApprovalTimeline> build() async {
    _generation++;
    ref.watch(authorizationEpochProvider);
    ref.watch(approvalHistoryRevisionProvider);
    if (query.clientId != null &&
        ref.watch(
          alternativeClientAccessProvider.select(
            (ids) => ids.contains(query.clientId),
          ),
        )) {
      return _emptyTimeline;
    }
    return _read(ref.watch(foodAlternativeApprovalRepositoryProvider), null);
  }

  Future<ApprovalTimeline> _read(
    FoodAlternativeApprovalRepository repository,
    String? cursor,
  ) async {
    final filters = query.filters;
    final clientId = query.clientId;
    final List<ApprovalHistoryItem> entries;
    final String? next;
    if (clientId == null) {
      final page = await repository.history(
        foodId: filters.foodId,
        exchangeListId: filters.exchangeListId,
        action: filters.action,
        from: filters.from,
        through: filters.through,
        after: cursor,
      );
      entries = page.entries.map(ApprovalHistoryItem.general).toList();
      next = page.nextCursor;
    } else {
      final page = await repository.clientHistory(
        clientId: clientId,
        includeGeneralChanges: query.includeGeneral,
        foodId: filters.foodId,
        exchangeListId: filters.exchangeListId,
        action: filters.action,
        eventType: filters.eventType,
        from: filters.from,
        through: filters.through,
        after: cursor,
      );
      entries = page.entries.map(ApprovalHistoryItem.client).toList();
      next = page.nextCursor;
    }
    if (next != null && next == cursor) {
      throw const AuthorizationFailure('Could not read the next history page.');
    }
    return (entries: entries, next: next, loadingMore: false, pageError: null);
  }

  Future<void> loadMore() async {
    final previous = state.asData?.value;
    final cursor = previous?.next;
    if (previous == null || previous.loadingMore || cursor == null) return;
    final generation = _generation;
    state = AsyncData((
      entries: previous.entries,
      next: cursor,
      loadingMore: true,
      pageError: null,
    ));
    final repository = ref.read(foodAlternativeApprovalRepositoryProvider);
    try {
      final page = await _read(repository, cursor);
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData((
        entries: {
          for (final item in [...previous.entries, ...page.entries])
            (item.relationship.kind, item.id): item,
        }.values.toList(),
        next: page.next,
        loadingMore: false,
        pageError: null,
      ));
    } catch (error, stack) {
      if (!ref.mounted || generation != _generation) return;
      if (error is AuthorizationRequestFailure &&
          error.apiCode == 'invalid-history-cursor') {
        // The old cursor may belong to an earlier client assignment.
        state = const AsyncData(_emptyTimeline);
        state = const AsyncLoading();
        final restarted = await AsyncValue.guard(() => _read(repository, null));
        if (ref.mounted && generation == _generation) {
          if (alternativeAccessDenied(restarted.error)) {
            state = const AsyncData(_emptyTimeline);
          }
          state = restarted;
        }
      } else if (alternativeAccessDenied(error)) {
        // AsyncNotifier keeps the last value on error. Remove private rows first.
        state = const AsyncData(_emptyTimeline);
        state = AsyncError(error, stack);
      } else {
        state = AsyncData((
          entries: previous.entries,
          next: cursor,
          loadingMore: false,
          pageError: error,
        ));
      }
    }
  }
}
