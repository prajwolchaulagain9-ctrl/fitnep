import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/food_catalogue_item.dart';
import '../authorization/authorization_repository.dart';

final foodCatalogueRepositoryProvider = Provider<FoodCatalogueRepository>(
  (ref) => FoodCatalogueRepository(ref.watch(authorizationRepositoryProvider)),
);

class FoodCatalogueRepository {
  const FoodCatalogueRepository(this._api);

  final AuthorizationRepository _api;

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
