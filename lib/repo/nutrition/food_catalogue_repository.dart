import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/food_catalogue_item.dart';
import '../../model/nutrition/food_restriction_reason.dart';
import '../authorization/authorization_repository.dart';

final foodCatalogueRepositoryProvider = Provider<FoodCatalogueRepository>(
  (ref) => FoodCatalogueRepository(ref.watch(authorizationRepositoryProvider)),
);

typedef FoodAlternatives = ({
  String group,
  List<({FoodCatalogueItem item, int grams, String search})> foods,
  FoodRestrictionReason? emptyReason,
  bool restrictionsChecked,
});

class FoodCatalogueRepository {
  const FoodCatalogueRepository(this._api);

  final AuthorizationRepository _api;

  Future<FoodAlternatives> alternatives(
    String name,
    String? portion, {
    String? foodId,
  }) async {
    final data = await _api.request(
      'food-alternatives',
      method: 'POST',
      data: {'name': name, 'portion': ?portion, 'food_id': ?foodId},
    );
    final foods = (data['foods'] as List).map((json) {
      final item = _parseFood(json);
      final grams = json['suggested_grams'] as int;
      if (!item.nutrition.isComplete ||
          grams <= 0 ||
          item.standardPortionUnit != 'g') {
        throw const FormatException('Invalid serving.');
      }
      final search = [
        item.name,
        ...json['aliases'] as List,
      ].join(' ').toLowerCase();
      return (item: item, grams: grams, search: search);
    }).toList();
    return (
      group: data['group'] as String,
      foods: foods,
      emptyReason: foods.isEmpty
          ? FoodRestrictionReason.fromApi(data['empty_reason'])
          : null,
      restrictionsChecked:
          foods.isNotEmpty && data['restrictions_checked'] == true,
    );
  }

  Future<FoodCatalogueItem> createCustom(Map<String, dynamic> details) async {
    final data = await _api.request(
      AppConstants.customFoodEndpoint,
      method: 'POST',
      data: details,
    );
    try {
      return _parseFood(data['food']);
    } on FormatException {
      throw const AuthorizationFailure('Could not read the saved custom food.');
    }
  }

  Future<List<FoodCatalogueItem>> search(String query) async {
    try {
      final data = await _api.request(
        AppConstants.foodCatalogueEndpoint,
        query: {'search': query.trim()},
      );
      final foods = data['foods'];
      if (foods is! List) {
        throw const FormatException('Missing catalogue foods.');
      }

      return List.unmodifiable(foods.map(_parseFood));
    } on FormatException {
      throw const AuthorizationFailure('Could not read the food catalogue.');
    }
  }

  FoodCatalogueItem _parseFood(Object? food) {
    if (food is! Map<String, dynamic>) {
      throw const FormatException('Invalid catalogue entry.');
    }
    return FoodCatalogueItem.fromJson(food);
  }
}
