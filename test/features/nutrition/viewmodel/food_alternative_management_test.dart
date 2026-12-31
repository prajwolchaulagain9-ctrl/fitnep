import 'dart:async';

import 'package:fitnep/model/nutrition/food_alternative_approval.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/viewmodel/nutrition/food_alternative_history.dart';
import 'package:fitnep/viewmodel/nutrition/food_alternatives.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../approval_ui_fixtures.dart';

const all = FoodAlternativeAudienceMode.allClients;
const except = FoodAlternativeAudienceMode.allExceptSelected;
const only = FoodAlternativeAudienceMode.selectedOnly;

ProviderContainer _container(ApprovalUiApi api) => ProviderContainer.test(
  overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
);

void main() {
  test(
    'new audiences and saved obsolete selections retain distinct meanings',
    () {
      final general = ApprovalAudienceDraft(null, null);
      expect(general.mode, all);
      expect(general.payload, isNull);
      final contextual = ApprovalAudienceDraft(null, clientA);
      expect(contextual.mode, only);
      expect(contextual.payload!.clientIds, [clientA.id]);
      expect(contextual.reselected, isEmpty);

      final saved = approval(
        revoked: true,
        audience: restrictedAudience(ids: [], obsolete: 2),
      );
      final edit = ApprovalAudienceDraft(saved, clientA);
      expect(edit.mode, only);
      expect(edit.valid, isTrue);
      expect(
        edit.payload,
        isNull,
        reason: 'Reactivation keeps the persisted restricted audience',
      );
      edit.toggle(clientA.id, true);
      expect(edit.requiresObsoleteReview, isTrue);
      expect(edit.reselected, [clientA.id]);
      edit.replacingObsolete = true;
      expect(edit.payload!.clientIds, [clientA.id]);
      edit.chooseMode(except);
      expect(edit.selected, isEmpty);
      expect(edit.reselected, isEmpty);
      expect(edit.valid, isFalse);
      for (var index = 0; index < FoodAlternativeAudience.maxClients; index++) {
        expect(edit.toggle('client-$index', true), isTrue);
      }
      expect(edit.toggle('one-more', true), isFalse);
      expect(edit.payload!.mode, except);
      expect(edit.payload!.clientIds.length, 100);
    },
  );

  test(
    'group search includes alternative labels and exchange-list-only approvals',
    () {
      final exchange = approval(
        kind: FoodAlternativeApprovalKind.exchangeListApproval,
      );
      final records = [approval(revoked: true), exchange];
      final foods = {originalId: originalFood, optionId: optionFood};
      final groups = groupApprovalFoods(
        records: records,
        catalogue: foods,
        lists: {listId: activeExchangeList},
        query: 'brown rice',
        filter: ApprovalFilter.approved,
      );
      expect(
        groups.map((group) => group.foodId),
        containsAll([originalId, optionId]),
      );
      expect(groups.every((group) => group.records.single == exchange), isTrue);
      expect(
        matchesApprovalFilter(
          approval(available: false),
          ApprovalFilter.approved,
        ),
        isFalse,
      );
    },
  );

  test('reads management through sparse pages and batches client eligibility in groups of 50', () async {
    final api = ApprovalUiApi();
    api.configurationResponse = (request) async {
      if (request.query['client_id'] != null) {
        return {'approvals': [], 'next_cursor': null};
      }
      final after = request.query['after'];
      return {
        'approvals': [
          if (after != null)
            for (var i = 0; i < 51; i++)
              {
                ...approval(alternativeId: 'candidate-$i').toJson(),
                'id': (i + 1).toRadixString(16).padLeft(64, '0'),
              },
        ],
        'next_cursor': after == null ? 'next' : null,
      };
    };
    final container = _container(api);
    final result = await container.read(
      alternativeEligibilityProvider((clientId: clientA.id, foodId: originalId))
          .future,
    );
    expect(result.length, 51);
    expect(
      result.values.every(
        (decision) =>
            decision.reason == FoodAlternativeDecisionReason.audienceRestricted,
      ),
      isTrue,
    );
    expect(
      api.calls
          .where((call) => call.path.endsWith('/eligibility'))
          .map((call) => (call.query['alternative_food_id'] as List).length),
      [50, 1],
    );
  });

  test(
    'mutations preserve revisions and avoid rewriting an unchanged audience',
    () async {
      final rows = [
        approval(revoked: true, revision: 3, audience: restrictedAudience()),
        approval(
          kind: FoodAlternativeApprovalKind.foodPairExclusion,
          revision: 7,
        ),
        approval(
          kind: FoodAlternativeApprovalKind.clientExclusion,
          clientId: clientA.id,
          list: listId,
          revision: 5,
        ),
      ];
      final api = ApprovalUiApi(records: rows);
      final container = _container(api);
      final keep = container.listen(approvalChangesProvider, (_, _) {});
      final changes = keep.read();
      await changes.save(approvalChangeFor(rows.first), saved: rows.first);
      await changes.save(
        approvalChangeFor(rows[1]),
        saved: rows[1],
        revoke: true,
      );
      await changes.save(
        approvalChangeFor(rows.last),
        saved: rows.last,
        revoke: true,
      );
      expect(api.writes.map((call) => call.data['revision']), [3, 7, 5]);
      expect(api.writes.first.data.containsKey('audience_mode'), isFalse);
      expect(api.writes.last.data['exchange_list_id'], listId);
      expect(api.records.first.audience!.clientIds, [clientA.id]);
      expect(
        api.records.skip(1).every((row) => !isActiveApproval(row)),
        isTrue,
      );
    },
  );

  test(
    'retry resets an invalid cursor once and a denied page clears the timeline',
    () async {
      final api = ApprovalUiApi();
      final provider = approvalTimelineProvider((
        clientId: clientA.id,
        includeGeneral: true,
        filters: emptyApprovalHistoryFilters,
      ));
      final restart = Completer<Map<String, dynamic>>();
      var firstRead = true;
      api.historyResponse = (request) async {
        if (request.query['after'] == 'stale') {
          throw approvalFailure(400, 'invalid-history-cursor');
        }
        if (firstRead) {
          firstRead = false;
          return {
            'entries': [personalEvent()],
            'next_cursor': 'stale',
          };
        }
        return restart.future;
      };
      final container = _container(api);
      container.listen(provider, (_, _) {});
      final initial = await container.read(provider.future);
      expect(initial.entries, hasLength(1));
      expect(initial.next, 'stale');
      final controller = container.read(provider.notifier);
      final restarting = controller.loadMore();
      await container.pump();
      expect(container.read(provider).isLoading, isTrue);
      expect(container.read(provider).value?.entries ?? [], isEmpty);
      restart.complete({'entries': <Object>[], 'next_cursor': 'stale'});
      await restarting;
      final calls = api.calls.where(
        (call) => call.path.endsWith('/client-history'),
      );
      expect(calls.map((call) => call.query['after']), [null, 'stale', null]);
      expect(
        calls.every((call) => call.query['include_general_changes'] == 'true'),
        isTrue,
      );
      api.deniedClient = clientA.id;
      await controller.loadMore();
      final denied = container.read(provider);
      expect(denied.hasError, isTrue);
      expect(denied.value?.entries ?? [], isEmpty);
    },
  );

  test('a late response cannot populate a different client timeline', () async {
    final api = ApprovalUiApi();
    final pending = Completer<Map<String, dynamic>>();
    api.historyResponse = (request) async =>
        request.query['client_id'] == clientA.id
        ? pending.future
        : {
            'entries': [personalEvent(label: 'Client B timeline')],
            'next_cursor': null,
          };
    final container = _container(api);
    final a = approvalTimelineProvider((
      clientId: clientA.id,
      includeGeneral: false,
      filters: emptyApprovalHistoryFilters,
    ));
    final b = approvalTimelineProvider((
      clientId: clientB.id,
      includeGeneral: false,
      filters: emptyApprovalHistoryFilters,
    ));
    final first = container.listen(a, (_, _) {});
    first.close();
    final second = await container.read(b.future);
    pending.complete({
      'entries': [personalEvent(label: 'Client A timeline')],
      'next_cursor': null,
    });
    await container.pump();
    expect(
      second.entries.single.client!.after.foodLabels[originalId],
      'Client B timeline',
    );
  });
}
