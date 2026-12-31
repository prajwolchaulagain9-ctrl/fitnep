import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/authorization/assigned_client.dart';
import 'package:fitnep/model/nutrition/exchange_list.dart';
import 'package:fitnep/model/nutrition/food_alternative_approval.dart';
import 'package:fitnep/model/nutrition/food_catalogue_item.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const originalId = 'bhat-cooked';
const optionId = 'brown-rice-long-grain-cooked';
const ownerId = 'dietitian-test';
const clientA = (id: 'client-a', name: 'Prakriti Subedi');
const clientB = (id: 'client-b', name: 'Maya Rai');
const originalName = 'Cooked white rice · भात';
const optionName = 'Long-grain brown rice · खैरो चामल';
const listId = 'test-list';
const listName = 'Breakfast grains and other cereal alternatives';
const approvalPath = 'food-alternative-approvals';
const stamp = '2026-09-21T22:05:00.000Z';

Map<String, dynamic> catalogueFood(String id, String name) => {
  'id': id,
  'name': name,
  'standard_portion_size': 100,
  'standard_portion_unit': 'g',
  'calories_kcal': 140,
  'protein_g': 3,
  'carbohydrates_g': 29,
  'fat_g': 0.6,
  'allergen_tags': <String>[],
  'is_custom': false,
};

final catalogue = [
  catalogueFood(originalId, originalName),
  catalogueFood(optionId, optionName),
];
final originalFood = FoodCatalogueItem.fromJson(catalogue.first);
final optionFood = FoodCatalogueItem.fromJson(catalogue.last);

Map<String, dynamic> exchangeJson({bool archived = false}) => {
  'id': listId,
  'name': listName,
  'description': 'Choices for breakfast.',
  'food_group': 'cereals_grains',
  'status': archived ? 'archived' : 'active',
  'revision': 1,
  'items': [
    for (final item in catalogue)
      {'food_id': item['id'], 'name': item['name'], 'unit': 'g', 'amount': 100},
  ],
};

FoodAlternativeApproval approval({
  FoodAlternativeApprovalKind kind = FoodAlternativeApprovalKind.foodApproval,
  bool revoked = false,
  int revision = 1,
  bool available = true,
  bool archived = false,
  String alternativeId = optionId,
  String? clientId,
  String? sourceId = originalId,
  String? list,
  Map<String, dynamic> audience = const {},
}) => FoodAlternativeApproval.fromJson({
  'id': switch (kind) {
    FoodAlternativeApprovalKind.foodApproval => 'a' * 64,
    FoodAlternativeApprovalKind.exchangeListApproval => 'b' * 64,
    FoodAlternativeApprovalKind.foodPairExclusion => 'c' * 64,
    FoodAlternativeApprovalKind.clientExclusion => 'd' * 64,
  },
  'dietitian_id': ownerId,
  'status': revoked ? 'revoked' : 'active',
  'revision': revision,
  'kind': kind.apiName,
  'created_at': stamp,
  'updated_at': stamp,
  'created_by': ownerId,
  'updated_by': ownerId,
  'references_available': available,
  if (kind != FoodAlternativeApprovalKind.exchangeListApproval) ...{
    'original_food_id': ?sourceId,
    'alternative_food_id': alternativeId,
  },
  if (kind == FoodAlternativeApprovalKind.clientExclusion)
    'client_id': clientId,
  if (kind == FoodAlternativeApprovalKind.exchangeListApproval ||
      list != null) ...{
    'exchange_list_id': list ?? listId,
    'exchange_list_status': archived ? 'archived' : 'active',
  },
  ...audience,
});

Map<String, dynamic> restrictedAudience({
  String mode = 'selected_only',
  List<String> ids = const ['client-a'],
  int obsolete = 0,
}) => {
  'audience_mode': mode,
  'audience_client_ids': ids,
  'audience_obsolete_count': obsolete,
  'audience_selection_count': ids.length + obsolete,
};

Map<String, dynamic> generalEvent({
  String? reason = 'General configuration note',
}) => {
  'id': '12345678901234567890',
  'approval_id': 'a' * 64,
  'kind': 'food_approval',
  'original_food_id': originalId,
  'alternative_food_id': optionId,
  'actor_id': ownerId,
  'dietitian_id': ownerId,
  'action': 'food_approval_updated',
  'occurred_at': stamp,
  'before': {
    'food_labels': {
      originalId: 'Historical white rice',
      optionId: 'Historical brown rice',
    },
    'status': 'active',
    'revision': 1,
    ...restrictedAudience(),
  },
  'after': {
    'food_labels': {
      originalId: 'Historical white rice',
      optionId: 'Historical brown rice',
    },
    'status': 'active',
    'revision': 2,
    ...restrictedAudience(
      mode: 'all_except_selected',
      ids: ['client-a', 'client-b'],
    ),
  },
  'reason': ?reason,
};

Map<String, dynamic> personalEvent({String? label}) => {
  'id': '12345678901234567890',
  'approval_id': 'a' * 64,
  'kind': 'food_approval',
  'original_food_id': originalId,
  'alternative_food_id': optionId,
  'actor_id': ownerId,
  'action': 'food_approval_updated',
  'occurred_at': stamp,
  'event_scope': 'client_specific',
  'event_type': 'audience_changed',
  'before': {
    'food_labels': {
      originalId: label ?? 'Historical white rice',
      optionId: 'Historical brown rice',
    },
    'audience_mode': 'selected_only',
    'client_configuration': 'explicitly_included',
  },
  'after': {
    'food_labels': {
      originalId: label ?? 'Historical white rice',
      optionId: 'Historical brown rice',
    },
    'audience_mode': 'selected_only',
    'client_configuration': 'not_explicitly_configured',
  },
};

AuthorizationRequestFailure approvalFailure(int status, [String? apiCode]) =>
    AuthorizationRequestFailure(
      'Sensitive server error for test',
      host: 'fixture.test',
      type: DioExceptionType.badResponse,
      statusCode: status,
      apiCode: apiCode,
    );

AssignedClient _client(({String id, String name}) client) =>
    AssignedClient.fromJson({
      'id': client.id,
      'full_name': client.name,
      'email': '',
    });

typedef Request = ({
  String path,
  String method,
  Map<String, dynamic> query,
  Map<String, dynamic> data,
});

class ApprovalUiApi extends Fake implements AuthorizationRepository {
  ApprovalUiApi({List<FoodAlternativeApproval> records = const []})
    : records = records.toList();

  final List<FoodAlternativeApproval> records;
  final calls = <Request>[];
  final directoryCalls = <(String?, String?)>[];
  bool archived = false;
  String? deniedClient;
  Object? nextWriteFailure;
  void Function()? beforeWriteFailure;
  Completer<void>? holdWrite;
  Future<Map<String, dynamic>> Function(Request)? historyResponse;
  Future<Map<String, dynamic>> Function(Request)? eligibilityResponse;
  Future<Map<String, dynamic>> Function(Request)? configurationResponse;

  Iterable<Request> get writes =>
      calls.where((request) => request.method == 'PUT');

  @override
  Future<AssignedClientPage> assignedClients({
    String? search,
    String? after,
    AssignedClientPlanStatus? planStatus,
  }) async {
    directoryCalls.add((search, after));
    final clients = [
      for (final client in [clientA, clientB])
        if (client.id != deniedClient &&
            client.name.toLowerCase().contains(search?.toLowerCase() ?? ''))
          _client(client),
    ];
    return (
      clients: after == null
          ? clients.take(1).toList()
          : clients.skip(1).toList(),
      nextCursor: after == null && clients.length > 1 ? 'more' : null,
    );
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    final call = (
      path: path,
      method: method,
      query: query ?? <String, dynamic>{},
      data: data ?? <String, dynamic>{},
    );
    calls.add(call);
    final client = query?['client_id'] ?? data?['client_id'];
    if (client != null && client == deniedClient) throw approvalFailure(403);
    switch (path) {
      case 'food-catalogue':
        final search = (query?['search'] as String? ?? '').toLowerCase();
        return {
          'foods': catalogue
              .where(
                (item) =>
                    (item['name'] as String).toLowerCase().contains(search),
              )
              .toList(),
        };
      case 'exchange-lists':
        return {
          'lists': [
            if (query?['status'] == (archived ? 'archived' : 'active'))
              exchangeJson(archived: archived),
          ],
          'counts': {'active': archived ? 0 : 1, 'archived': archived ? 1 : 0},
          'limits': {'active_max': 100, 'archived_max': 100},
        };
      case '$approvalPath/history':
      case '$approvalPath/client-history':
        if (historyResponse case final read?) return read(call);
        return {
          'entries': [if (client == null) generalEvent() else personalEvent()],
          'next_cursor': null,
        };
      case '$approvalPath/eligibility':
        if (eligibilityResponse case final read?) return read(call);
        final ids = query!['alternative_food_id'] as List<String>;
        return {
          'decisions': [
            for (final id in ids)
              {
                'alternative_food_id': id,
                'approved': false,
                'reason': 'audience_restricted',
              },
          ],
        };
      case approvalPath:
        if (method == 'GET') {
          if (configurationResponse case final read?) return read(call);
          return {
            'approvals': [
              for (final record in records)
                if (record.relationship.clientId == client &&
                    (query?['kind'] == null ||
                        record.relationship.kind.apiName == query?['kind']))
                  record.toJson(),
            ],
            'next_cursor': null,
          };
        }
        await holdWrite?.future;
        if (nextWriteFailure case final error?) {
          nextWriteFailure = null;
          beforeWriteFailure?.call();
          throw error;
        }
        return _write(data!);
      default:
        throw StateError('Unexpected fixture request: $path');
    }
  }

  Map<String, dynamic> _write(Map<String, dynamic> data) {
    final kind = FoodAlternativeApprovalKind.values.firstWhere(
      (kind) => kind.apiName == data['kind'],
    );
    final index = records.indexWhere(
      (record) =>
          record.relationship.kind == kind &&
          record.relationship.originalFoodId == data['original_food_id'] &&
          record.relationship.alternativeFoodId ==
              data['alternative_food_id'] &&
          record.relationship.exchangeListId == data['exchange_list_id'] &&
          record.relationship.clientId == data['client_id'],
    );
    final previous = index == -1 ? null : records[index];
    if ((previous?.revision ?? 0) != data['revision']) {
      throw approvalFailure(409, 'approval-changed');
    }
    final row = approval(
      kind: kind,
      revoked: data['status'] == 'revoked',
      revision: (data['revision'] as int) + 1,
      archived: archived,
      alternativeId: data['alternative_food_id'] as String? ?? optionId,
      sourceId: data['original_food_id'] as String?,
      clientId: data['client_id'] as String?,
      list: data['exchange_list_id'] as String?,
      audience: data.containsKey('audience_mode')
          ? restrictedAudience(
              mode: data['audience_mode'] as String,
              ids: data['audience_client_ids'] as List<String>,
            )
          : previous?.audience?.toRequestJson() ?? {},
    );
    if (previous == null) {
      records.add(row);
    } else {
      records[index] = row;
    }
    return {'approval': row.toJson()};
  }
}

final activeExchangeList = ExchangeList.fromJson(exchangeJson());
