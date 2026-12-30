import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/nutrition/food_alternative_approval.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_alternative_approval_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const rice = 'bhat-cooked';
const brownRice = 'brown-rice-long-grain-cooked';
const owner = 'dietitian-1';
const timestamp = '2025-09-20T04:00:00.000Z';
final approvalId = 'a' * 64;
const pair = {
  'kind': 'food_approval',
  'original_food_id': rice,
  'alternative_food_id': brownRice,
};

Map<String, dynamic> approvalJson(Map<String, Object?> relationship) => {
  'id': approvalId,
  ...relationship,
  'status': 'active',
  'revision': 1,
  'dietitian_id': owner,
  'created_at': timestamp,
  'updated_at': timestamp,
  'created_by': owner,
  'updated_by': owner,
};

Map<String, dynamic> auditJson() => {
  'id': '12345678901234567890',
  'approval_id': approvalId,
  ...pair,
  'dietitian_id': owner,
  'actor_id': owner,
  'action': 'food_approval_removed',
  'occurred_at': timestamp,
  'before': {
    'status': 'active',
    'revision': 1,
    'food_labels': {rice: 'White rice', brownRice: 'Brown rice'},
  },
  'after': {
    'status': 'revoked',
    'revision': 2,
    'food_labels': {rice: 'Renamed white rice', brownRice: 'Brown rice'},
  },
  'reason': 'Review complete',
};

void main() {
  test('round-trips all relationship kinds and preserves food direction', () {
    final relationships = [
      pair,
      {'kind': 'exchange_list_approval', 'exchange_list_id': 'list-1'},
      {...pair, 'kind': 'food_pair_exclusion'},
      {
        'kind': 'client_exclusion',
        'client_id': 'client-1',
        'alternative_food_id': brownRice,
      },
      {
        ...pair,
        'kind': 'client_exclusion',
        'client_id': 'client-1',
        'exchange_list_id': 'list-1',
      },
    ];
    for (final relationship in relationships) {
      final json = approvalJson(relationship);
      final approval = FoodAlternativeApproval.fromJson(json);
      expect(approval.toJson(), json);
      expect(approval.relationship.toJson(), relationship);
      expect(approval.createdAt.isUtc, isTrue);
    }
    final reverse = FoodAlternativeRelationship.fromJson({
      ...pair,
      'original_food_id': brownRice,
      'alternative_food_id': rice,
    });
    expect(reverse.originalFoodId, brownRice);
    expect(reverse.alternativeFoodId, rice);
  });

  test(
    'round-trips immutable before and after history and optional reasons',
    () {
      final json = auditJson();
      final entry = FoodAlternativeApprovalHistoryEntry.fromJson(json);
      expect(entry.action, FoodAlternativeApprovalAction.foodApprovalRemoved);
      expect(entry.before!.foodLabels[rice], 'White rice');
      expect(entry.after.foodLabels[rice], 'Renamed white rice');
      expect(entry.reason, 'Review complete');
      expect(entry.toJson(), json);
      expect(
        () => entry.before!.foodLabels[rice] = 'Edited',
        throwsUnsupportedError,
      );
      expect(
        FoodAlternativeApprovalHistoryEntry.fromJson({...json, 'reason': null})
            .reason,
        isNull,
      );
    },
  );

  test(
    'round-trips an exchange group snapshot with historic member labels',
    () {
      final json = auditJson()
        ..remove('original_food_id')
        ..remove('alternative_food_id')
        ..addAll({
          'kind': 'exchange_list_approval',
          'exchange_list_id': 'list-1',
          'action': 'exchange_list_approval_added',
          'before': null,
          'after': {
            'status': 'active',
            'revision': 1,
            'food_labels': {rice: 'White rice', brownRice: 'Brown rice'},
            'exchange_list_name': 'Cereals',
            'exchange_list_revision': 4,
          },
          'reason': null,
        });
      expect(FoodAlternativeApprovalHistoryEntry.fromJson(json).toJson(), json);
    },
  );

  test('rejects malformed fields, references and history transitions', () {
    for (final invalid in [
      {'kind': 'category'},
      {'original_food_id': 'Cooked rice'},
      {'alternative_food_id': rice},
      {'alternative_food_id': null},
      {'client_id': 'client-1'},
      {'exchange_list_id': 'list-1'},
      {'kind': 'client_exclusion'},
      {'status': 'archived'},
      {'revision': 0},
      {'created_at': '2025-02-30T04:00:00.000Z'},
      {'updated_at': '2025-09-19T04:00:00.000Z'},
      {'created_by': 'somebody-else'},
    ]) {
      expect(
        () => FoodAlternativeApproval.fromJson({
          ...approvalJson(pair),
          ...invalid,
        }),
        throwsFormatException,
        reason: invalid.toString(),
      );
    }
    for (final invalid in [
      {'action': 'exchange_list_approval_removed'},
      {'action': 'food_approval_added'},
      {'occurred_at': 0},
      {'before': null},
      {'after': null},
      {'reason': 'x' * 501},
      {'reason': 'private\x00reason'},
    ]) {
      expect(
        () => FoodAlternativeApprovalHistoryEntry.fromJson({
          ...auditJson(),
          ...invalid,
        }),
        throwsFormatException,
        reason: invalid.toString(),
      );
    }
  });

  test(
    'sends client and food filters without an owner and preserves sparse pages',
    () async {
      final api = _ApprovalApi({'approvals': [], 'next_cursor': approvalId});
      final repository = FoodAlternativeApprovalRepository(api);
      final page = await repository.list(
        clientId: 'client-1',
        foodId: rice,
        kind: FoodAlternativeApprovalKind.clientExclusion,
        after: 'b' * 64,
      );
      expect(api.path, 'food-alternative-approvals');
      expect(api.query, {
        'client_id': 'client-1',
        'food_id': rice,
        'kind': 'client_exclusion',
        'after': 'b' * 64,
      });
      expect(page.entries, isEmpty);
      expect(page.nextCursor, approvalId);
    },
  );

  test('passes history filters and decodes the response page', () async {
    final api = _ApprovalApi({
      'entries': [auditJson()],
      'next_cursor': null,
    });
    final page = await FoodAlternativeApprovalRepository(api).history(
      foodId: rice,
      action: FoodAlternativeApprovalAction.foodApprovalRemoved,
      from: '2025-09-20',
      through: '2025-09-22',
    );
    expect(api.path, 'food-alternative-approvals/history');
    expect(api.query, {
      'food_id': rice,
      'action': 'food_approval_removed',
      'from': '2025-09-20',
      'through': '2025-09-22',
    });
    expect(page.entries.single.after.foodLabels[rice], 'Renamed white rice');
    expect(page.nextCursor, isNull);
  });

  test(
    'surfaces request errors and rejects malformed response pages',
    () async {
      const denied = AuthorizationFailure('Permission denied.');
      final api = _ApprovalApi({}, error: denied);
      await expectLater(
        FoodAlternativeApprovalRepository(api).history(),
        throwsA(same(denied)),
      );
      for (final response in [
        {'approvals': []},
        {
          'approvals': [42],
          'next_cursor': null,
        },
        {'approvals': [], 'next_cursor': 123},
      ]) {
        await expectLater(
          FoodAlternativeApprovalRepository(_ApprovalApi(response)).list(),
          throwsA(isA<AuthorizationFailure>()),
        );
      }
    },
  );
}

class _ApprovalApi extends Fake implements AuthorizationRepository {
  _ApprovalApi(this.response, {this.error});

  final Map<String, dynamic> response;
  final AuthorizationFailure? error;
  String? path;
  Map<String, dynamic>? query;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(method, 'GET');
    expect(data, isNull);
    this.path = path;
    this.query = query;
    if (error case final failure?) throw failure;
    return response;
  }
}
