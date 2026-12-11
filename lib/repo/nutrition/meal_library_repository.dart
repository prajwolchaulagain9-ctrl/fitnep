import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/library_meal.dart';
import '../authorization/authorization_repository.dart';

final mealLibraryRepositoryProvider = Provider<MealLibraryRepository>(
  (ref) => MealLibraryRepository(ref.watch(authorizationRepositoryProvider)),
);

/// The signed-in dietitian's own meal library. The backend scopes every
/// request to the caller, so no account or client ID is ever sent.
class MealLibraryRepository {
  const MealLibraryRepository(this._api);

  final AuthorizationRepository _api;

  Future<LibraryMealList> list({
    LibraryMealStatus status = LibraryMealStatus.active,
    LibraryMealType? mealType,
  }) async {
    final data = await _api.request(
      AppConstants.mealLibraryEndpoint,
      query: {'status': status.apiName, 'meal_type': ?mealType?.apiName},
    );
    try {
      return LibraryMealList.fromJson(data);
    } on FormatException {
      throw const AuthorizationFailure('Could not read your meal library.');
    }
  }

  Future<LibraryMeal> create(
    LibraryMealDraft draft, {
    required String requestId,
  }) => _meal(
    AppConstants.mealLibraryEndpoint,
    method: 'POST',
    data: {...draft.toJson(), 'request_id': requestId},
  );

  Future<LibraryMeal> update(LibraryMeal meal, LibraryMealDraft draft) => _meal(
    AppConstants.mealLibraryMealEndpoint(meal.id),
    method: 'PATCH',
    data: {...draft.toJson(), 'revision': meal.revision},
  );

  Future<LibraryMeal> archive(LibraryMeal meal) => _meal(
    '${AppConstants.mealLibraryMealEndpoint(meal.id)}/archive',
    method: 'POST',
    data: {'revision': meal.revision},
  );

  Future<LibraryMeal> restore(LibraryMeal meal) => _meal(
    '${AppConstants.mealLibraryMealEndpoint(meal.id)}/restore',
    method: 'POST',
    data: {'revision': meal.revision},
  );

  Future<LibraryMeal> _meal(
    String path, {
    required String method,
    required Map<String, dynamic> data,
  }) async {
    final result = await _api.request(path, method: method, data: data);
    try {
      final meal = result['meal'];
      if (meal is! Map) throw const FormatException('Missing saved meal.');
      return LibraryMeal.fromJson(Map<String, dynamic>.from(meal));
    } on FormatException {
      throw const AuthorizationFailure('Could not read the saved meal.');
    }
  }
}
