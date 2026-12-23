import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    "Given a Nepali search, when the food catalogue repository runs, then the search passes through and the standard portion is decoded",
    () async {
      final api = _CatalogueApi({
        'foods': [
          {
            'id': 'dahi-plain',
            'name': 'Dahi (plain curd)',
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'calories_kcal': 60,
            'protein_g': 3.1,
            'carbohydrates_g': 3,
            'fat_g': 4,
            'allergen_tags': ['milk'],
            'is_custom': false,
          },
        ],
      });

      final results = await FoodCatalogueRepository(api).search('  दही  ');

      expect(api.lastQuery, {'search': 'दही'});
      expect(results.single.id, 'dahi-plain');
      expect(results.single.standardPortionSize, 100);
      expect(results.single.standardPortionUnit, 'g');
      expect(results.single.caloriesKcal, 60);
      expect(results.single.allergenTags, ['milk']);
    },
  );

  test("Given no matches or a malformed response, when the catalogue is searched, then no matches stay distinct from a malformed response", () async {
    final empty = FoodCatalogueRepository(_CatalogueApi({'foods': []}));
    final malformed = FoodCatalogueRepository(
      _CatalogueApi({
        'foods': [42],
      }),
    );

    expect(await empty.search('no food'), isEmpty);
    await expectLater(
      malformed.search('no food'),
      throwsA(isA<AuthorizationFailure>()),
    );
  });
}

class _CatalogueApi extends Fake implements AuthorizationRepository {
  _CatalogueApi(this.response);

  final Map<String, dynamic> response;
  Map<String, dynamic>? lastQuery;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'food-catalogue');
    expect(method, 'GET');
    lastQuery = query;
    return response;
  }
}
