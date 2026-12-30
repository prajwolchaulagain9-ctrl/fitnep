import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/food_alternative_approval.dart';
import '../authorization/authorization_repository.dart';

final foodAlternativeApprovalRepositoryProvider =
    Provider<FoodAlternativeApprovalRepository>(
      (ref) => FoodAlternativeApprovalRepository(
        ref.watch(authorizationRepositoryProvider),
      ),
    );

typedef FoodAlternativeApprovalPage<T> = ({
  List<T> entries,
  String? nextCursor,
});

class FoodAlternativeApprovalRepository {
  const FoodAlternativeApprovalRepository(this._api);

  final AuthorizationRepository _api;

  /// A client scope contains that client's exclusions. Omit [clientId] for
  /// the signed-in dietitian's general configuration.
  Future<FoodAlternativeApprovalPage<FoodAlternativeApproval>> list({
    String? clientId,
    String? foodId,
    FoodAlternativeApprovalKind? kind,
    bool includeInactive = false,
    String? after,
  }) => _readPage(
    AppConstants.foodAlternativeApprovalsEndpoint,
    {
      'client_id': ?clientId,
      'food_id': ?foodId,
      'kind': ?kind?.apiName,
      if (includeInactive) 'status': 'all',
      'after': ?after,
    },
    'approvals',
    FoodAlternativeApproval.fromJson,
  );

  /// [from] and [through] are inclusive Nepal calendar dates (YYYY-MM-DD).
  Future<FoodAlternativeApprovalPage<FoodAlternativeApprovalHistoryEntry>>
  history({
    String? clientId,
    String? foodId,
    String? exchangeListId,
    FoodAlternativeApprovalAction? action,
    String? from,
    String? through,
    String? after,
  }) => _readPage(
    '${AppConstants.foodAlternativeApprovalsEndpoint}/history',
    {
      'client_id': ?clientId,
      'food_id': ?foodId,
      'exchange_list_id': ?exchangeListId,
      'action': ?action?.apiName,
      'from': ?from,
      'through': ?through,
      'after': ?after,
    },
    'entries',
    FoodAlternativeApprovalHistoryEntry.fromJson,
  );

  /// Use revision zero for the first approval and the saved revision to reactivate.
  Future<FoodAlternativeApproval> approveFoodAlternative({
    required String originalFoodId,
    required String alternativeFoodId,
    int revision = 0,
    String? reason,
  }) => _activate(
    FoodAlternativeApprovalKind.foodApproval,
    {
      'original_food_id': originalFoodId,
      'alternative_food_id': alternativeFoodId,
    },
    revision,
    reason,
  );

  Future<FoodAlternativeApproval> revokeFoodApproval(
    FoodAlternativeApproval approval, {
    String? reason,
  }) => _revoke(approval, FoodAlternativeApprovalKind.foodApproval, reason);

  Future<FoodAlternativeApproval> approveExchangeList({
    required String exchangeListId,
    int revision = 0,
    String? reason,
  }) => _activate(
    FoodAlternativeApprovalKind.exchangeListApproval,
    {'exchange_list_id': exchangeListId},
    revision,
    reason,
  );

  Future<FoodAlternativeApproval> revokeExchangeListApproval(
    FoodAlternativeApproval approval, {
    String? reason,
  }) => _revoke(
    approval,
    FoodAlternativeApprovalKind.exchangeListApproval,
    reason,
  );

  Future<FoodAlternativeApproval> excludeFoodPair({
    required String originalFoodId,
    required String alternativeFoodId,
    int revision = 0,
    String? reason,
  }) => _activate(
    FoodAlternativeApprovalKind.foodPairExclusion,
    {
      'original_food_id': originalFoodId,
      'alternative_food_id': alternativeFoodId,
    },
    revision,
    reason,
  );

  Future<FoodAlternativeApproval> removeFoodPairExclusion(
    FoodAlternativeApproval approval, {
    String? reason,
  }) =>
      _revoke(approval, FoodAlternativeApprovalKind.foodPairExclusion, reason);

  Future<FoodAlternativeApproval> excludeClientAlternative({
    required String clientId,
    required String alternativeFoodId,
    String? originalFoodId,
    String? exchangeListId,
    int revision = 0,
    String? reason,
  }) => _activate(
    FoodAlternativeApprovalKind.clientExclusion,
    {
      'client_id': clientId,
      'alternative_food_id': alternativeFoodId,
      'original_food_id': ?originalFoodId,
      'exchange_list_id': ?exchangeListId,
    },
    revision,
    reason,
  );

  Future<FoodAlternativeApproval> removeClientExclusion(
    FoodAlternativeApproval approval, {
    String? reason,
  }) => _revoke(approval, FoodAlternativeApprovalKind.clientExclusion, reason);

  Future<FoodAlternativeApproval> _activate(
    FoodAlternativeApprovalKind kind,
    Map<String, dynamic> references,
    int revision,
    String? reason,
  ) => _changeStatus(
    {'kind': kind.apiName, ...references},
    FoodAlternativeApprovalStatus.active,
    revision,
    reason,
  );

  Future<FoodAlternativeApproval> _revoke(
    FoodAlternativeApproval approval,
    FoodAlternativeApprovalKind kind,
    String? reason,
  ) async {
    if (approval.relationship.kind != kind) {
      throw const AuthorizationFailure(
        'Choose an approval of the correct type.',
      );
    }
    return _changeStatus(
      approval.relationship.toJson(),
      FoodAlternativeApprovalStatus.revoked,
      approval.revision,
      reason,
    );
  }

  Future<FoodAlternativeApproval> _changeStatus(
    Map<String, dynamic> relationship,
    FoodAlternativeApprovalStatus status,
    int revision,
    String? reason,
  ) async {
    try {
      final data = await _api.request(
        AppConstants.foodAlternativeApprovalsEndpoint,
        method: 'PUT',
        data: {
          ...relationship,
          'status': status.name,
          'revision': revision,
          'reason': ?reason,
        },
      );
      final approval = data['approval'];
      if (approval is! Map<String, dynamic>) {
        throw const FormatException('Invalid approval response.');
      }
      return FoodAlternativeApproval.fromJson(approval);
    } on FormatException {
      throw const AuthorizationFailure(
        'Could not confirm the approval change.',
      );
    }
  }

  Future<FoodAlternativeApprovalPage<T>> _readPage<T>(
    String path,
    Map<String, dynamic> query,
    String key,
    T Function(Map<String, dynamic>) decode,
  ) async {
    try {
      final data = await _api.request(path, query: query);
      final rows = data[key];
      final next = data['next_cursor'];
      if (rows is! List ||
          !data.containsKey('next_cursor') ||
          (next != null && (next is! String || next.isEmpty))) {
        throw const FormatException('Invalid approval page.');
      }
      return (
        entries: List<T>.unmodifiable(
          rows.map((row) {
            if (row is! Map<String, dynamic>) {
              throw const FormatException('Invalid approval entry.');
            }
            return decode(row);
          }),
        ),
        nextCursor: next as String?,
      );
    } on FormatException {
      throw const AuthorizationFailure(
        'Could not read food alternative approvals.',
      );
    }
  }
}
