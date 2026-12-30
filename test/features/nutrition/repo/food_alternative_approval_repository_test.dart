import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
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
  test(
    'decodes management availability separately from the saved status',
    () async {
      final managed = {
        ...approvalJson({
          'kind': 'exchange_list_approval',
          'exchange_list_id': 'list-1',
        }),
        'references_available': false,
        'exchange_list_status': 'archived',
      };
      final api = _ApprovalApi({
        'approvals': [managed],
        'next_cursor': null,
      });
      final repository = FoodAlternativeApprovalRepository(api);
      final page = await repository.list(includeInactive: true);
      final approval = page.entries.single;
      expect(approval.status, FoodAlternativeApprovalStatus.active);
      expect(approval.referencesAvailable, isFalse);
      expect(approval.exchangeListStatus, ApprovalExchangeListStatus.archived);
      expect(approval.toJson(), managed);
      expect(
        FoodAlternativeApproval.fromJson(approvalJson(pair))
            .referencesAvailable,
        isNull,
      );

      api.response = {
        'approvals': [
          {...managed, 'references_available': 'false'},
        ],
        'next_cursor': null,
      };
      await expectLater(
        repository.list(includeInactive: true),
        throwsA(isA<AuthorizationFailure>()),
      );
    },
  );

  test(
    'preserves the HTTP 409 approval-changed code through the API client',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/'));
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.method, 'PUT');
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {
                    'code': 'approval-changed',
                    'error':
                        'This approval changed. Refresh before continuing.',
                  },
                ),
              ),
            );
          },
        ),
      );
      final repository = FoodAlternativeApprovalRepository(
        AuthorizationRepository(dio, _Firestore()),
      );
      await expectLater(
        repository.approveExchangeList(exchangeListId: 'list-1', revision: 1),
        throwsA(
          isA<AuthorizationRequestFailure>()
              .having((error) => error.statusCode, 'statusCode', 409)
              .having((error) => error.apiCode, 'apiCode', 'approval-changed'),
        ),
      );
    },
  );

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

  test(
    'creates, revokes and reactivates a directional approval using revisions',
    () async {
      final api = _ApprovalApi({'approval': approvalJson(pair)});
      final repository = FoodAlternativeApprovalRepository(api);
      final approval = await repository.approveFoodAlternative(
        originalFoodId: rice,
        alternativeFoodId: brownRice,
        reason: 'Review complete',
      );
      expect(api.path, 'food-alternative-approvals');
      expect(api.method, 'PUT');
      expect(api.query, isNull);
      expect(api.data, {
        ...pair,
        'status': 'active',
        'revision': 0,
        'reason': 'Review complete',
      });
      expect(approval.relationship.alternativeFoodId, brownRice);
      api.response = {
        'approval': {...approvalJson(pair), 'status': 'revoked', 'revision': 2},
      };
      final revoked = await repository.revokeFoodApproval(approval);
      expect(api.data, {...pair, 'status': 'revoked', 'revision': 1});
      expect(revoked.status, FoodAlternativeApprovalStatus.revoked);
      api.response = {
        'approval': {...approvalJson(pair), 'revision': 3},
      };
      final restored = await repository.approveFoodAlternative(
        originalFoodId: rice,
        alternativeFoodId: brownRice,
        revision: revoked.revision,
      );
      expect(restored.revision, 3);
      expect(api.data, {...pair, 'status': 'active', 'revision': 2});
    },
  );

  test(
    'sends group, pair and client exclusion mutations with the expected scope',
    () async {
      final api = _ApprovalApi({});
      final repository = FoodAlternativeApprovalRepository(api);
      final group = {
        'kind': 'exchange_list_approval',
        'exchange_list_id': 'list-1',
      };
      final pairExclusion = {...pair, 'kind': 'food_pair_exclusion'};
      final clientExclusion = {
        ...pair,
        'kind': 'client_exclusion',
        'client_id': 'client-1',
        'exchange_list_id': 'list-1',
      };
      api.response = {'approval': approvalJson(group)};
      final groupApproval = await repository.approveExchangeList(
        exchangeListId: 'list-1',
      );
      expect(api.data, {...group, 'status': 'active', 'revision': 0});
      await repository.revokeExchangeListApproval(
        groupApproval,
        reason: 'Closed',
      );
      expect(api.data, {
        ...group,
        'status': 'revoked',
        'revision': 1,
        'reason': 'Closed',
      });

      api.response = {'approval': approvalJson(pairExclusion)};
      final blocked = await repository.excludeFoodPair(
        originalFoodId: rice,
        alternativeFoodId: brownRice,
      );
      expect(api.data, {...pairExclusion, 'status': 'active', 'revision': 0});
      await repository.removeFoodPairExclusion(blocked);
      expect(api.data, {...pairExclusion, 'status': 'revoked', 'revision': 1});

      api.response = {'approval': approvalJson(clientExclusion)};
      await repository.excludeClientAlternative(
        clientId: 'client-1',
        alternativeFoodId: brownRice,
      );
      expect(api.data, {
        'kind': 'client_exclusion',
        'client_id': 'client-1',
        'alternative_food_id': brownRice,
        'status': 'active',
        'revision': 0,
      });
      final excluded = await repository.excludeClientAlternative(
        clientId: 'client-1',
        originalFoodId: rice,
        alternativeFoodId: brownRice,
        exchangeListId: 'list-1',
      );
      expect(api.data, {...clientExclusion, 'status': 'active', 'revision': 0});
      await repository.removeClientExclusion(excluded);
      expect(api.data, {
        ...clientExclusion,
        'status': 'revoked',
        'revision': 1,
      });
      await expectLater(
        repository.revokeFoodApproval(excluded),
        throwsA(isA<AuthorizationFailure>()),
      );

      api.response = {'approvals': [], 'next_cursor': null};
      await repository.list(clientId: 'client-1', includeInactive: true);
      expect(api.query, {'client_id': 'client-1', 'status': 'all'});
    },
  );

  test('propagates mutation validation, permission, conflict and connection failures', () async {
    for (final (status, code, type) in [
      (400, 'invalid-argument', DioExceptionType.badResponse),
      (403, 'permission-denied', DioExceptionType.badResponse),
      (409, 'approval-changed', DioExceptionType.badResponse),
      (null, null, DioExceptionType.connectionError),
    ]) {
      final error = AuthorizationRequestFailure(
        'Request failed',
        host: 'example.test',
        type: type,
        statusCode: status,
        apiCode: code,
      );
      final api = _ApprovalApi({}, error: error);
      await expectLater(
        FoodAlternativeApprovalRepository(api)
            .approveExchangeList(exchangeListId: 'list-1'),
        throwsA(same(error)),
      );
    }
    await expectLater(
      FoodAlternativeApprovalRepository(_ApprovalApi({'approval': 1}))
          .approveExchangeList(exchangeListId: 'list-1'),
      throwsA(isA<AuthorizationFailure>()),
    );
  });
}

class _Firestore extends Fake implements FirebaseFirestore {}

class _ApprovalApi extends Fake implements AuthorizationRepository {
  _ApprovalApi(this.response, {this.error});

  Map<String, dynamic> response;
  final AuthorizationFailure? error;
  String? path;
  String? method;
  Map<String, dynamic>? data;
  Map<String, dynamic>? query;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    this.method = method;
    this.data = data;
    this.path = path;
    this.query = query;
    if (error case final failure?) throw failure;
    return response;
  }
}
