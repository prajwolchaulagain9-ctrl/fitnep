import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/exchange_list.dart';
import '../authorization/authorization_repository.dart';

final exchangeListRepositoryProvider = Provider<ExchangeListRepository>(
  (ref) => ExchangeListRepository(ref.watch(authorizationRepositoryProvider)),
);

/// The signed-in dietitian's own exchange lists. The backend scopes every
/// request to the caller, so no account or client ID is ever sent.
class ExchangeListRepository {
  const ExchangeListRepository(this._api);

  final AuthorizationRepository _api;

  Future<ExchangeListCollection> list({
    ExchangeListStatus status = ExchangeListStatus.active,
    ExchangeFoodGroup? foodGroup,
  }) async {
    final data = await _api.request(
      AppConstants.exchangeListsEndpoint,
      query: {'status': status.apiName, 'food_group': ?foodGroup?.apiName},
    );
    try {
      return ExchangeListCollection.fromJson(data);
    } on FormatException {
      throw const AuthorizationFailure('Could not read your exchange lists.');
    }
  }

  Future<ExchangeList> create(
    ExchangeListDraft draft, {
    required String requestId,
  }) => _list(
    AppConstants.exchangeListsEndpoint,
    method: 'POST',
    data: {...draft.toJson(), 'request_id': requestId},
  );

  Future<ExchangeList> update(ExchangeList list, ExchangeListDraft draft) =>
      _list(
        AppConstants.exchangeListEndpoint(list.id),
        method: 'PATCH',
        data: {...draft.toJson(), 'revision': list.revision},
      );

  Future<ExchangeList> archive(ExchangeList list) => _list(
    '${AppConstants.exchangeListEndpoint(list.id)}/archive',
    method: 'POST',
    data: {'revision': list.revision},
  );

  Future<ExchangeList> restore(ExchangeList list) => _list(
    '${AppConstants.exchangeListEndpoint(list.id)}/restore',
    method: 'POST',
    data: {'revision': list.revision},
  );

  Future<ExchangeList> _list(
    String path, {
    required String method,
    required Map<String, dynamic> data,
  }) async {
    final result = await _api.request(path, method: method, data: data);
    try {
      final list = result['list'];
      if (list is! Map) throw const FormatException('Missing list.');
      return ExchangeList.fromJson(Map<String, dynamic>.from(list));
    } on FormatException {
      throw const AuthorizationFailure('Could not read the exchange list.');
    }
  }
}
