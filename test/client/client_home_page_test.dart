import 'dart:async';

import 'package:fitnep/nutrition/models/diet_plan.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';

import 'package:fitnep/client/screens/client_meals_page.dart';
import 'package:fitnep/client/widgets/food_alternatives.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  // Regression protection: a meal may count as reported only once the server
  // saved it, and a double tap must not report it twice.
  testWidgets(
    "Given a meal save fails, when the failure returns, then the meal stays pending and is not sent twice",
    (tester) async {
      final gate = Completer<void>();
      final repository = _MealPlanRepository()..writeGate = gate;
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final mark = find.byKey(const ValueKey('mark_meal_meal-1'));
      await tester.ensureVisible(mark);
      await tester.tap(mark);
      await tester.pumpAndSettle();
      final skipped = find.byKey(const ValueKey('meal_status_skipped'));
      await tester.ensureVisible(skipped);
      await tester.tap(skipped);
      await tester.pump();
      final save = find.byKey(const Key('save_meal_status_button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.tap(save, warnIfMissed: false);
      await tester.pump();

      expect(repository.writes, hasLength(1));
      expect(find.text('Saving…'), findsOneWidget);
      repository.writeGate = null;
      gate.completeError(StateError('Network unavailable'));
      await tester.pumpAndSettle();

      expect(repository.statuses, isEmpty);
      expect(
        find.text(
          'Could not save this meal. Check your connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reported meals: 0'), findsOneWidget);
      expect(find.text('Pending meals: 3'), findsOneWidget);
      expect(find.text('Adherence: 0%'), findsOneWidget);

      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.writes, hasLength(2));
      expect(find.text('Meal saved as Skipped.'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 2'), findsOneWidget);
      expect(find.text('Adherence: 0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  // Two foods can share a name, so alternatives must be looked up by the ID the
  // dietitian planned, also for their own custom foods.
  testWidgets(
    'Given a planned custom food, when meal details open, then alternatives use its ID',
    (tester) async {
      final customId = 'custom-${'a' * 64}';
      final repository = _MealPlanRepository(
        schedule: {
          'scheduled_date': _mealToday,
          'today': _mealToday,
          'day': 1,
          'plan_period': {'start': _mealToday, 'end': _mealToday},
          'statuses': <String, dynamic>{},
          'plan': {
            'id': 'tracking-plan',
            'version': 2,
            'days': [
              {
                'meals': [
                  {
                    'title': 'Lunch',
                    'items': [
                      {
                        'food_id': customId,
                        'name': 'Oats',
                        'amount': 60,
                        'unit': 'g',
                      },
                    ],
                  },
                ],
              },
            ],
          },
        },
      );
      await _openDailyMeals(tester, repository);
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('meal_card_meal-0'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      final button = tester.widget<FoodAlternativesButton>(
        find.byType(FoodAlternativesButton),
      );
      expect(button.name, 'Oats');
      expect(button.foodId, customId);
    },
  );
}

Future<void> _openDailyMeals(
  WidgetTester tester,
  AuthorizationRepository repository,
) => tester.pumpWidget(
  ProviderScope(
    overrides: [authorizationRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(
      theme: AppTheme.light,
      home: const ClientMealsPage(clientId: 'authenticated-client'),
    ),
  ),
);

const _mealYesterday = '2026-12-31';
const _mealToday = '2027-01-01';
const _mealTomorrow = '2027-01-02';
const _mealEmptyDate = '2027-01-03';
const _mealLastDate = '2027-01-04';

Map<String, dynamic> _dailyMealsResponse(
  String date,
  Map<String, String> statuses,
) => {
  'plan': date == _mealEmptyDate
      ? null
      : {
          'id': 'tracking-plan',
          'version': 2,
          'days': [
            const DietPlanDay(1, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '18:30',
                foods: [DietPlanFood(name: 'Chiura', portion: '1 bowl')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(2, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:15',
                foods: [DietPlanFood(name: 'Rice', portion: '150g')],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.breakfast,
                time: '07:30',
                foods: [
                  DietPlanFood(name: 'Oats', portion: '1 bowl'),
                  DietPlanFood(name: 'Milk', portion: '200ml'),
                ],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.snack,
                time: '16:15',
                foods: [DietPlanFood(name: 'Banana', portion: '1 piece')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(3, [
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:00',
                foods: [DietPlanFood(name: 'Dal', portion: '1 cup')],
                notes: '',
              ),
            ]).toJson(),
            const DietPlanDay(4, []).toJson(),
            const DietPlanDay(5, [
              DietPlanMeal(
                type: DietMealType.lunch,
                time: '12:30',
                foods: [DietPlanFood(name: 'Roti', portion: '2 pieces')],
                notes: '',
              ),
              DietPlanMeal(
                type: DietMealType.dinner,
                time: '19:00',
                foods: [DietPlanFood(name: 'Dal', portion: '1 cup')],
                notes: '',
              ),
            ]).toJson(),
          ],
        },
  'day':
      [
        _mealYesterday,
        _mealToday,
        _mealTomorrow,
        _mealEmptyDate,
        _mealLastDate,
      ].indexOf(date) +
      1,
  'scheduled_date': date,
  'today': _mealToday,
  'plan_period': {'start': _mealYesterday, 'end': _mealLastDate},
  'statuses': Map<String, dynamic>.of(statuses),
};

class _MealPlanRepository extends Fake implements AuthorizationRepository {
  _MealPlanRepository({this.schedule});

  /// Replaces the usual sample plan.
  final Map<String, dynamic>? schedule;
  final writes = <Map<String, dynamic>>[];
  final statusesByDate = <String, Map<String, String>>{_mealToday: {}};
  final recordsByDate = <String, Map<String, Map<String, dynamic>>>{
    _mealToday: {},
  };
  final dates = <String?>[];
  Map<String, String> get statuses => statusesByDate[_mealToday]!;
  Map<String, Map<String, dynamic>> get records => recordsByDate[_mealToday]!;
  int get loads => dates.length;
  Completer<void>? writeGate;
  Object? writeError;

  Map<String, dynamic> _response(String date) {
    final records = recordsByDate[date] ?? const {};
    Map<String, dynamic> withRecords(Map<String, dynamic> response) => {
      ...response,
      if (records.isNotEmpty) 'records': records,
    };
    return withRecords(_dailyMealsResponse(date, statusesByDate[date] ?? {}));
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'clients/authenticated-client/daily-meals');
    if (method == 'PUT') {
      final write = Map<String, dynamic>.of(data!);
      expect(write['scheduled_date'], _mealToday);
      writes.add(write);
      if (writeError case final error?) throw error;
      if (writeGate case final gate?) await gate.future;
      final mealKey = write['meal_key'] as String;
      final existing = statuses.containsKey(mealKey);
      final edit = write['edit'] == true;
      final extended = write.containsKey('adherence_status');
      if (existing && !edit) {
        final record = records[mealKey];
        return {
          'status': statuses[mealKey],
          'already_recorded': true,
          if (extended) ...{
            'tracking_state': 'logged',
            'adherence_status':
                record?['adherence_status'] ??
                (statuses[mealKey] == 'skipped' ? 'skipped' : 'followed'),
            'record': ?record,
          },
        };
      }
      final status = write['status'] as String;
      statuses[mealKey] = status;
      if (!extended) {
        return {'status': status, 'already_recorded': existing};
      }
      const timestamp = '2027-01-01T00:00:00.000Z';
      final previous = records[mealKey];
      final record = <String, dynamic>{
        'client_id': 'authenticated-client',
        'plan_id': write['plan_id'],
        'plan_version': write['plan_version'],
        'meal_id': mealKey,
        'meal_name': write['meal_name'] ?? 'Meal',
        'tracking_state': 'logged',
        'adherence_status': write['adherence_status'],
        if (write['note'] case final String note when note.isNotEmpty)
          'note': note,
        if (write['photo_url'] case final String photo when photo.isNotEmpty)
          'photo_url': photo,
        'local_date': write['local_date'],
        'timezone': write['timezone'],
        'logged_at': previous?['logged_at'] ?? timestamp,
        'updated_at': timestamp,
      };
      records[mealKey] = record;
      return {
        'status': status,
        'already_recorded': existing,
        'tracking_state': 'logged',
        'adherence_status': record['adherence_status'],
        'record': record,
      };
    }
    expect(method, 'GET');
    final date = query?['date'] as String?;
    dates.add(date);
    return schedule ?? _response(date ?? _mealToday);
  }
}
