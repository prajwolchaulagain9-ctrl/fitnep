import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:fitnep/client/models/client_meals.dart';
import 'package:fitnep/client/providers/client_daily_meals.dart';
import 'package:fitnep/client/providers/food_swap.dart';
import 'package:fitnep/client/widgets/food_swap_sheet.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const rice = {
  'food_id': 'bhat-cooked',
  'name': 'Bhat',
  'unit': 'g',
  'amount': 200,
  'kcal': 258,
};
const quinoa = {
  'food_id': 'quinoa-cooked',
  'name': 'Quinoa',
  'unit': 'g',
  'amount': 215,
  'kcal': 258,
};
const preview = {
  'original': rice,
  'options': [
    {'token': 'approved', 'replacement': quinoa},
  ],
};
const schedule = <String, dynamic>{
  'plan': {
    'id': 'plan-1',
    'version': 2,
    'days': [
      {
        'day': 1,
        'meals': [
          {
            'title': 'Lunch',
            'items': [rice],
          },
          {
            'title': 'Dinner',
            'items': [rice],
          },
        ],
      },
    ],
  },
  'day': 1,
  'scheduled_date': '2026-12-31',
  'statuses': <String, dynamic>{},
};

class _Api extends Fake implements AuthorizationRepository {
  final calls = <Map<String, dynamic>>[];
  final endpoints = <(String, String)>[];
  Completer<Map<String, dynamic>>? confirmation;
  Future<Map<String, dynamic>>? pendingPreview;
  Map<String, dynamic> options = preview;
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    endpoints.add((method, path));
    calls.add(data!);
    if (data['action'] == 'confirm') {
      if (confirmation case final pending?) return pending.future;
      return {'confirmed': true};
    }
    if (pendingPreview case final pending?) return pending;
    return options;
  }
}

class _Firestore extends Fake implements FirebaseFirestore {}

AuthorizationRequestFailure rejection(String code) =>
    AuthorizationRequestFailure(
      'The server rejected the swap.',
      host: 'example.test',
      type: DioExceptionType.badResponse,
      statusCode: 400,
      apiCode: code,
    );

Future<void> _openSwap(
  WidgetTester tester,
  _Api api, {
  ThemeData? theme,
  bool largeText = false,
  Future<ClientMealSchedule> Function()? loadSchedule,
}) async {
  final day = clientMealDayFromJson(schedule)!;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(api),
        if (loadSchedule != null)
          clientDailyMealsProvider.overrideWith((_, client) async {
            expect(client, 'client');
            return loadSchedule();
          }),
      ],
      child: MaterialApp(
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
        home: Scaffold(
          body: SafeArea(
            child: FoodSwapButton(
              clientId: 'client',
              day: day,
              meal: day.meals.first,
              index: 0,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextButton, 'Swap food'));
  await tester.pump();
  await tester.pumpAndSettle();
  expect(api.endpoints, [('POST', 'clients/client/daily-meals/swaps')]);
}

const screening =
    'Checked against your recorded allergies and dietary restrictions.';

void main() {
  registerSwapRestrictionFlow();

  testWidgets(
    'Given no swap options, when the preview opens, then the supplied reason appears',
    (tester) async {
      for (final (reason, title) in [
        ('restrictions-conflict', 'No compatible alternatives'),
        ('restriction-information-required', 'More information needed'),
        (null, 'No approved swap with matching calories'),
        ('future-reason', 'No approved swap with matching calories'),
        (42, 'No approved swap with matching calories'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _openSwap(
          tester,
          _Api()..options = {'options': [], 'empty_reason': ?reason},
        );
        expect(find.textContaining(title), findsOneWidget, reason: '$reason');
        expect(find.text('Confirm swap'), findsNothing);
        expect(find.text(screening), findsNothing);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(FoodSwapButton), findsOneWidget);
      }
    },
  );

  testWidgets(
    'Given sign-in, access or connection failures, when a swap fails, then each shows its own message',
    (tester) async {
      for (final (status, type, message) in [
        (401, DioExceptionType.badResponse, 'Your session has ended.'),
        (403, DioExceptionType.badResponse, 'You do not have permission'),
        (
          503,
          DioExceptionType.badResponse,
          'The service is temporarily unavailable.',
        ),
        (null, DioExceptionType.connectionTimeout, 'The request timed out.'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final api = _Api()..confirmation = Completer();
        await _openSwap(tester, api);
        await tester.tap(find.text('Quinoa'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm swap'));
        api.confirmation!.completeError(
          AuthorizationRequestFailure(
            message,
            host: 'example.test',
            type: type,
            statusCode: status,
            apiCode: 'restrictions-conflict',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(find.text('Reload options'), findsOneWidget);
        expect(find.text('Refresh alternatives'), findsNothing);
        expect(find.text('New serving'), findsNothing);
      }
    },
  );

  for (final version in [2, 3]) {
    testWidgets(
      'Given a stale swap, when Meals reloads, then the next preview uses v$version',
      (tester) async {
        final api = _Api()..confirmation = Completer();
        final latest = Completer<ClientMealSchedule>();
        var scheduleLoads = 0;
        await _openSwap(
          tester,
          api,
          loadSchedule: () {
            scheduleLoads++;
            return latest.future;
          },
        );
        await tester.tap(find.text('Quinoa'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm swap'));
        api.confirmation!.completeError(rejection('swap-unavailable'));
        await tester.pumpAndSettle();
        expect(find.text('This swap is no longer available'), findsOneWidget);
        expect(
          find.text('This alternative is no longer suitable'),
          findsNothing,
        );
        expect(find.text('Confirm swap'), findsNothing);
        await tester.tap(find.text('Refresh'));
        await tester.tap(find.text('Refresh'));
        await tester.pump();
        expect(scheduleLoads, 1);
        expect(api.calls, hasLength(2));
        latest.complete(
          clientMealScheduleFromJson({
            ...schedule,
            'plan': {
              ...schedule['plan'] as Map<String, dynamic>,
              'version': version,
            },
          }),
        );
        await tester.pumpAndSettle();
        if (version == 3) {
          expect(api.calls, hasLength(2));
          expect(find.text('Your meal has changed'), findsOneWidget);
          expect(find.text('Quinoa'), findsNothing);
        } else {
          expect(api.calls, hasLength(3));
          expect(api.calls.last, api.calls.first);
          expect(find.text('Quinoa'), findsOneWidget);
        }
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(FoodSwapButton), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Given a 320 pixel screen with large text, when the keyboard opens, then swap search fits',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final api = _Api()
        ..options = {
          ...preview,
          'restrictions_checked': true,
          'options': [
            for (var i = 0; i < 6; i++)
              {
                'token': '$i',
                'replacement': {...quinoa, 'name': 'Quinoa $i'},
              },
          ],
        };
      await _openSwap(tester, api, theme: AppTheme.dark, largeText: true);
      final search = find.byType(TextField);
      await tester.ensureVisible(search);
      await tester.showKeyboard(search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.enterText(search, 'dahi');
      await tester.pumpAndSettle();
      expect(find.textContaining('No matches'), findsOneWidget);
      expect(find.text('No compatible alternatives'), findsNothing);
      expect(find.text(screening), findsNothing);
      await tester.enterText(search, 'quinoa 1');
      await tester.pumpAndSettle();
      final matching = find.text('Quinoa 1');
      await tester.ensureVisible(matching);
      await tester.tap(matching);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Confirm swap').hitTestable(), findsOneWidget);
      expect(find.text('Quinoa 0'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('Given a swap request, when transport errors occur, then swap codes, authorization and network failures remain distinct', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/'));
    addTearDown(dio.close);
    final container = ProviderContainer(
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(
          AuthorizationRepository(dio, _Firestore()),
        ),
      ],
    );
    addTearDown(container.dispose);
    final day = clientMealDayFromJson(schedule)!;
    for (final (status, code) in [
      (400, 'restrictions-conflict'),
      (400, 'restriction-information-required'),
      (400, 'swap-unavailable'),
      (401, 'unauthenticated'),
      (403, 'permission-denied'),
      (null, null),
    ]) {
      final type = status == null
          ? DioExceptionType.connectionError
          : DioExceptionType.badResponse;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: type,
              response: status == null
                  ? null
                  : Response(
                      requestOptions: options,
                      statusCode: status,
                      data: {'code': code, 'error': 'Server error.'},
                    ),
            ),
          );
        },
      );
      dio.interceptors.add(interceptor);
      await expectLater(
        container.read(foodSwapProvider)(
          'client',
          day,
          'meal-0',
          0,
          token: 'token',
        ),
        throwsA(
          isA<AuthorizationRequestFailure>()
              .having((error) => error.apiCode, 'code', code)
              .having(
                (error) => error.isAccessDenied,
                'access denied',
                status == 401 || status == 403,
              )
              .having(
                (error) => error.isConnectionFailure,
                'connection failure',
                status == null,
              ),
        ),
      );
      dio.interceptors.remove(interceptor);
    }
  });

  test('Given a published plan, when a daily meal is swapped, then only the selected meal changes', () {
    final day = clientMealDayFromJson({
      ...schedule,
      'food_swaps': [
        {'meal_key': 'meal-0', 'index': 0, 'replacement': quinoa},
      ],
    })!;
    expect(day.meals.first.foods.single, (
      name: 'Quinoa',
      portion: '215 g',
      foodId: 'quinoa-cooked',
    ));
    expect(day.meals.last.foods.single.name, 'Bhat');
    expect(day.version, 2);
    expect(
      clientMealDayFromJson(schedule)!.meals.first.foods.single.name,
      'Bhat',
    );
  });

  // Legacy IDs belong to another catalogue, so sending one could look up the
  // wrong food's alternatives.
  test('Given foods from different sources, when alternatives are requested, then only nutrition catalogue foods carry an ID', () {
    final day = clientMealDayFromJson({
      ...schedule,
      'plan': {
        'id': 'plan-1',
        'version': 2,
        'status': 'published',
        'created_at': '2026-12-01T00:00:00Z',
        'food_items': [
          {
            'food_id': 'milk',
            'name': 'Milk',
            'unit': 'ml',
            'amount': 200,
            'slot': {'day': 2, 'meal': 'snack'},
          },
        ],
        'foods': [
          {'id': 'rice', 'name': 'Rice'},
        ],
        'meal_days': [
          {
            'meals': [
              {
                'food_ids': ['rice'],
              },
            ],
          },
        ],
      },
    })!;
    expect(day.meals.single.foods.single, (
      name: 'Rice',
      portion: null,
      foodId: null,
    ));
    expect(
      clientMealDayFromJson(schedule)!.meals.first.foods.single.foodId,
      'bhat-cooked',
    );
  });

  testWidgets(
    'Given a swap review, when the client compares servings and confirms, then only the selected token is sent',
    (tester) async {
      final api = _Api();
      await _openSwap(tester, api);
      expect(find.text('Confirm swap'), findsNothing);
      // Never claim a check that the server did not confirm.
      expect(find.text(screening), findsNothing);
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      expect(find.text('200 g'), findsOneWidget);
      expect(find.text('215 g'), findsOneWidget);
      expect(find.text('258.0 kcal'), findsNWidgets(2));
      expect(api.calls.single['action'], 'preview');
      final pending = api.confirmation = Completer();
      await tester.tap(find.text('Confirm swap'));
      await tester.pumpAndSettle();
      final saving = find.widgetWithText(FilledButton, 'Saving…');
      expect(tester.widget<FilledButton>(saving).onPressed, isNull);
      await tester.tap(saving, warnIfMissed: false);
      expect(api.calls, hasLength(2));
      expect(api.calls.last, {
        'action': 'confirm',
        'token': 'approved',
        'meal_key': 'meal-0',
        'index': 0,
        'scheduled_date': '2026-12-31',
        'plan_version': 2,
        'plan_id': 'plan-1',
      });
      pending.completeError(StateError('Approval changed'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm swap'), findsNothing);
      api.confirmation = null;
      await tester.tap(find.text('Reload options'));
      await tester.pumpAndSettle();
      expect(api.calls.last['action'], 'preview');
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm swap'));
      await tester.pumpAndSettle();
      expect(find.text('Review swap'), findsNothing);
    },
  );

  testWidgets(
    'Given a pending confirmation, when it completes during dismissal, then Meals stays open',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final api = _Api()..confirmation = pending;
      await _openSwap(tester, api);
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm swap'));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      pending.complete({'confirmed': true});
      await tester.pumpAndSettle();
      expect(find.byType(FoodSwapButton), findsOneWidget);
      expect(find.text('Review swap'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

void registerSwapRestrictionFlow({bool resizeView = true}) {
  for (final (reason, rejectionTitle, emptyTitle, width, theme) in [
    (
      'restrictions-conflict',
      'This alternative is no longer suitable',
      'No compatible alternatives',
      320.0,
      AppTheme.light,
    ),
    (
      'restriction-information-required',
      'Unable to verify this alternative',
      'More information needed',
      360.0,
      AppTheme.dark,
    ),
  ]) {
    testWidgets(
      'Given a swap rejected for $reason, when the client recovers, then the rejected selection is discarded',
      (tester) async {
        if (resizeView) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 640);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
        }
        final api = _Api()
          ..options = {
            ...preview,
            'restrictions_checked': true,
            'empty_reason': reason,
          }
          ..confirmation = Completer();
        await _openSwap(tester, api, theme: theme, largeText: true);
        expect(api.calls, [containsPair('action', 'preview')]);
        expect(find.text(screening), findsOneWidget);
        final candidate = find.text('Quinoa');
        await tester.ensureVisible(candidate);
        await tester.tap(candidate);
        await tester.pumpAndSettle();
        expect(find.text(screening), findsNothing);
        await tester.tap(find.text('Confirm swap'));
        api.confirmation!.completeError(rejection(reason));
        await tester.pumpAndSettle();
        expect(find.text(rejectionTitle), findsOneWidget);
        expect(find.text('Confirm swap'), findsNothing);
        expect(find.text('New serving'), findsNothing);
        expect(candidate, findsNothing);
        expect(find.textContaining('saved for'), findsNothing);
        expect(api.calls.map((call) => call['action']), ['preview', 'confirm']);

        final next = Completer<Map<String, dynamic>>();
        api.pendingPreview = next.future;
        final refresh = find.bySemanticsLabel('Refresh alternatives');
        await tester.ensureVisible(refresh);
        await tester.tap(refresh);
        await tester.tap(refresh);
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(api.calls, hasLength(3));
        expect(api.calls.last, api.calls.first);
        if (reason == 'restrictions-conflict') {
          next.complete({'options': [], 'empty_reason': reason});
          await tester.pumpAndSettle();
          expect(find.text(emptyTitle), findsOneWidget);
          expect(find.text('Confirm swap'), findsNothing);
          await tester.ensureVisible(find.byTooltip('Close'));
          await tester.tap(find.byTooltip('Close'));
        } else {
          const longName = 'Brown rice with a long descriptive catalogue name';
          next.complete({
            'original': rice,
            'options': [
              {
                'token': 'replacement-token',
                'replacement': {...quinoa, 'name': longName},
              },
            ],
            'restrictions_checked': true,
          });
          await tester.pumpAndSettle();
          expect(find.text(screening), findsOneWidget);
          await tester.ensureVisible(find.text(longName));
          await tester.tap(find.text(longName));
          await tester.pumpAndSettle();
          api.confirmation = null;
          await tester.tap(find.text('Confirm swap'));
          await tester.pumpAndSettle();
          expect(api.calls.last['token'], 'replacement-token');
        }
        await tester.pumpAndSettle();
        expect(find.byType(FoodSwapButton), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
