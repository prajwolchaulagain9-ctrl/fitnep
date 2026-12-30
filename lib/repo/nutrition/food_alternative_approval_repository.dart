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
    String? after,
  }) => _readPage(
    AppConstants.foodAlternativeApprovalsEndpoint,
    {
      'client_id': ?clientId,
      'food_id': ?foodId,
      'kind': ?kind?.apiName,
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
