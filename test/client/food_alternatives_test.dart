import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/client/widgets/food_alternatives.dart';
import 'package:fitnep/nutrition/data/food_catalogue_repository.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _Api extends Fake implements AuthorizationRepository {
  _Api(this.empty, {this.metadata = const {}});
  final bool empty;
  final Map<String, Object?> metadata;
  Completer<void>? firstRequest;
  int requests = 0;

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
    requests++;
    if (firstRequest case final pending? when requests == 1) {
      await pending.future;
    }
    return {
      ...metadata,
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
  Future<void> open(
    WidgetTester tester, {
    required bool empty,
    _Api? api,
    ThemeData? theme,
    bool largeText = false,
    bool loading = false,
  }) async {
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
            FoodCatalogueRepository(api ?? _Api(empty)),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: theme,
          builder: largeText
              ? (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(2),
                    disableAnimations: true,
                  ),
                  child: child!,
                )
              : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find alternatives'));
    if (loading) {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    } else {
      await tester.pumpAndSettle();
    }
  }

  const screening =
      'Checked against your recorded allergies and dietary restrictions.';

  testWidgets(
    'Given permitted foods, when a client searches, then nutrition scales to the suggested serving',
    (tester) async {
      await open(tester, empty: false);
      expect(find.text(screening), findsNothing);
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

  testWidgets(
    'Given empty results, when the client requests help, then Staff Support opens',
    (tester) async {
      await open(tester, empty: true);
      expect(find.text('No suitable alternative found.'), findsOneWidget);
      await tester.tap(find.text('Open Staff Support'));
      await tester.pumpAndSettle();
      expect(find.text('Support chat'), findsOneWidget);
    },
  );

  testWidgets(
    'Given screened foods, when the client searches, then only matching screened results show screening',
    (tester) async {
      await open(
        tester,
        empty: false,
        api: _Api(
          false,
          metadata: {
            'restrictions_checked': true,
            'empty_reason': 'restrictions-conflict',
          },
        ),
      );
      expect(find.text(screening), findsOneWidget);
      expect(find.text('Quinoa (cooked)'), findsOneWidget);
      expect(find.textContaining('Dahi'), findsNothing);
      expect(find.text('No compatible alternatives'), findsNothing);
      await tester.enterText(find.byType(TextField), 'dahi');
      await tester.pump();
      expect(find.textContaining('No matches'), findsOneWidget);
      expect(find.text(screening), findsNothing);
      expect(find.text('No compatible alternatives'), findsNothing);
    },
  );

  testWidgets(
    'Given no alternatives, when results load, then the supplied reason appears',
    (tester) async {
      for (final (reason, title) in [
        ('restrictions-conflict', 'No compatible alternatives'),
        ('restriction-information-required', 'More information needed'),
        ('future-code', 'No suitable alternative found.'),
        ({'unexpected': true}, 'No suitable alternative found.'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await open(
          tester,
          empty: true,
          api: _Api(
            true,
            metadata: {'empty_reason': reason, 'restrictions_checked': true},
          ),
        );
        expect(find.text(title), findsOneWidget);
        expect(find.text(screening), findsNothing);
        expect(find.text('Try again'), findsNothing);
        expect(find.text('Review intake'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsNothing);
        expect(find.text('Find alternatives'), findsOneWidget);
      }
    },
  );

  testWidgets(
    'Given a failed connection, when the client retries discovery, then loading recovers',
    (tester) async {
      final api = _Api(false)..firstRequest = Completer();
      await open(tester, empty: false, api: api, loading: true);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      api.firstRequest!.completeError(
        const AuthorizationRequestFailure(
          'Check your internet connection and try again.',
          host: 'example.test',
          type: DioExceptionType.connectionError,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Check your internet connection'),
        findsOneWidget,
      );
      expect(find.text('No compatible alternatives'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(api.requests, 2);
      expect(find.text('Quinoa (cooked)'), findsOneWidget);
    },
  );

  for (final (width, theme) in [
    (320.0, AppTheme.light),
    (360.0, AppTheme.dark),
  ]) {
    testWidgets(
      'Given a $width pixel screen at 2x text, when the keyboard opens, then discovery fits',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        await open(
          tester,
          empty: false,
          api: _Api(false, metadata: {'restrictions_checked': true}),
          theme: theme,
          largeText: true,
        );
        final search = find.byType(TextField);
        await tester.ensureVisible(search);
        await tester.showKeyboard(search);
        tester.view.viewInsets = const FakeViewPadding(bottom: 270);
        await tester.enterText(search, 'quinoa');
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(screening));
        expect(tester.takeException(), isNull);
        expect(find.text('Quinoa (cooked)'), findsOneWidget);
        await tester.ensureVisible(find.byTooltip('Close'));
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Find alternatives'), findsOneWidget);
      },
    );
  }
}
