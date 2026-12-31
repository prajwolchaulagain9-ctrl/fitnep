import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/view/client/widgets/food_alternatives.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _Api extends Fake implements AuthorizationRepository {
  _Api(this.empty);
  final bool empty;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'food-alternatives');
    expect(method, 'POST');
    expect(data, {
      'name': 'Rice',
      'portion': '200 g',
      if (!empty) 'food_id': 'bhat-cooked',
    });
    return {
      'group': 'Cooked grains',
      'foods': [
        if (!empty)
          {
            'name': 'Quinoa (cooked)',
            'id': 'quinoa-cooked',
            'aliases': ['किनोआ'],
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'suggested_grams': 215,
            'calories_kcal': 120,
            'protein_g': 4.4,
            'carbohydrates_g': 21.3,
            'fat_g': 1.92,
            'allergen_tags': [],
            'is_custom': false,
          },
      ],
    };
  }
}

void main() {
  Future<void> open(WidgetTester tester, {required bool empty}) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: FoodAlternativesButton(
              'Rice',
              '200 g',
              foodId: empty ? null : 'bhat-cooked',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.clientStaffSupport,
          builder: (_, _) => const Scaffold(body: Text('Support chat')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          foodCatalogueRepositoryProvider.overrideWithValue(
            FoodCatalogueRepository(_Api(empty)),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find alternatives'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Searches permitted foods and scales nutrition to the suggested serving',
    (tester) async {
      await open(tester, empty: false);
      expect(find.textContaining('215 g · 258 kcal'), findsOneWidget);
      expect(find.text('Protein 9.5 g'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'apple');
      await tester.pump();
      expect(find.textContaining('No matches'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'किनोआ');
      await tester.pump();
      expect(find.text('Quinoa (cooked)'), findsOneWidget);
    },
  );

  testWidgets('Empty results open the Staff Support route', (tester) async {
    await open(tester, empty: true);
    await tester.tap(find.text('Open Staff Support'));
    await tester.pumpAndSettle();
    expect(find.text('Support chat'), findsOneWidget);
  });
}
