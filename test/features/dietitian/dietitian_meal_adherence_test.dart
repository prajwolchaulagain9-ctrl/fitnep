import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/client/client_meal_record.dart';
import 'package:fitnep/model/client/meal_adherence.dart';
import 'package:fitnep/model/dietitian/dietitian_meal_adherence.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_meal_adherence_section.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_meal_adherence_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dietitian_fakes.dart';

void main() {
  final today = nepalCalendarDateString();
  final yesterday = _shift(today, -1);
  const plan = {
    'id': 'plan-1',
    'version': 3,
    'title': 'Balanced plan',
    'status': 'published',
  };

  Map<String, dynamic> dayJson({
    required String date,
    required List<Map<String, dynamic>> meals,
    int reported = 0,
    int pending = 0,
    double percentage = 0,
    Map<String, dynamic>? selectedPlan = plan,
    int? day,
  }) => emptyMealAdherenceJson(
    date: date,
    today: today,
    plan: selectedPlan,
    meals: meals,
    reported: reported,
    pending: pending,
    percentage: percentage,
    day: day,
    planPeriodStart: '2026-12-01',
    planPeriodEnd: '2026-12-31',
  );

  test("Given dietitian meal data, when the model recalculates, then it uses the shared meal adherence service", () {
    final json = dayJson(
      date: today,
      reported: 4,
      pending: 1,
      meals: [
        _loggedMealJson('meal-0', 'Breakfast', 'followed'),
        _loggedMealJson('meal-1', 'Lunch', 'partly_followed'),
        _loggedMealJson('meal-2', 'Snack', 'replaced'),
        _loggedMealJson('meal-3', 'Dinner', 'skipped'),
        mealAdherenceItemJson(
          key: 'meal-4',
          name: 'Late meal',
          planId: 'plan-1',
          planVersion: 3,
        ),
      ],
    );
    final day = DietitianMealAdherenceDay.fromJson(json, clientId: 'client-1');
    final expected = MealAdherenceService().calculateDay(
      clientId: 'client-1',
      planId: 'plan-1',
      planVersion: 3,
      localDate: today,
      scheduledMealIds: const [
        'meal-0',
        'meal-1',
        'meal-2',
        'meal-3',
        'meal-4',
      ],
      records: [
        for (final meal in day.meals)
          if (meal.isReported && meal.adherenceStatus != null)
            ClientMealRecord(
              clientId: 'client-1',
              planId: meal.planId,
              planVersion: meal.planVersion,
              mealId: meal.key,
              mealName: meal.name,
              trackingState: MealTrackingState.logged,
              adherenceStatus: meal.adherenceStatus,
              localDate: today,
              timezone: nepalTimezone,
              loggedAt: DateTime.utc(2026, 12, 17, 3),
              updatedAt: DateTime.utc(2026, 12, 17, 3),
            ),
      ],
    );
    expect(day.adherence, expected);
    expect(day.adherence.percentage, 50);
    expect(day.adherence.reportedMeals, 4);
    expect(day.adherence.pendingMeals, 1);
  });

  test("Given several clients, when meal adherence loads, then the cache and selected dates stay isolated per client", () async {
    final api = DietitianApi(
      mealAdherenceByClient: {
        'client-1': {
          today: dayJson(
            date: today,
            reported: 1,
            percentage: 100,
            meals: [_loggedMealJson('meal-0', 'Breakfast', 'followed')],
          ),
        },
        'client-2': {
          today: dayJson(
            date: today,
            selectedPlan: const {
              'id': 'plan-2',
              'version': 7,
              'title': 'Other plan',
              'status': 'published',
            },
            reported: 1,
            percentage: 0,
            meals: [
              mealAdherenceItemJson(
                key: 'meal-0',
                name: 'Dinner',
                planId: 'plan-2',
                planVersion: 7,
                trackingState: 'logged',
                adherenceStatus: 'skipped',
                loggedAt: '2026-12-17T02:00:00Z',
                updatedAt: '2026-12-17T03:15:00Z',
              ),
            ],
          ),
        },
      },
    );
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final firstSub = container.listen(
      dietitianMealAdherenceProvider('client-1'),
      (_, _) {},
    );
    addTearDown(firstSub.close);
    final secondSub = container.listen(
      dietitianMealAdherenceProvider('client-2'),
      (_, _) {},
    );
    addTearDown(secondSub.close);

    final first = await container.read(
      dietitianMealAdherenceProvider('client-1').future,
    );
    final second = await container.read(
      dietitianMealAdherenceProvider('client-2').future,
    );

    expect(first.plan?.id, 'plan-1');
    expect(first.adherence.percentage, 100);
    expect(second.plan?.id, 'plan-2');
    expect(second.plan?.version, 7);
    expect(second.adherence.percentage, 0);
    expect(api.mealAdherenceDates, [null, null]);
    expect(
      container.read(dietitianMealAdherenceDateProvider('client-1')),
      isNull,
    );
    expect(
      container.read(dietitianMealAdherenceDateProvider('client-2')),
      isNull,
    );

    final cached = await container.read(
      dietitianMealAdherenceProvider('client-1').future,
    );
    expect(cached.plan?.id, 'plan-1');
    expect(api.mealAdherenceDates.length, 2);
  });

  testWidgets(
    "Given a dietitian meal adherence view, when it shows, then it shows scoring, pending vs skipped, notes, photos, version, and edit history",
    (tester) async {
      final api = DietitianApi(
        mealAdherenceByDate: {
          today: dayJson(
            date: today,
            reported: 4,
            pending: 1,
            percentage: 50,
            day: 5,
            meals: [
              _loggedMealJson(
                'meal-0',
                'Breakfast',
                'followed',
                scheduledTime: '07:30',
                note: 'Ate all',
                photoUrl: 'https://example.test/breakfast.jpg',
                history: [
                  {
                    'previous_status': 'partly_followed',
                    'updated_status': 'followed',
                    'previous_note': 'Half',
                    'updated_note': 'Ate all',
                    'previous_photo_url': null,
                    'updated_photo_url': 'https://example.test/breakfast.jpg',
                    'edited_at': '2026-12-17T03:15:00Z',
                  },
                ],
              ),
              _loggedMealJson('meal-1', 'Lunch', 'partly_followed'),
              _loggedMealJson('meal-2', 'Snack', 'replaced'),
              _loggedMealJson('meal-3', 'Dinner', 'skipped'),
              mealAdherenceItemJson(
                key: 'meal-4',
                name: 'Late meal',
                planId: 'plan-1',
                planVersion: 3,
                scheduledTime: '22:00',
              ),
            ],
          ),
        },
      );
      await _pumpSection(tester, api);

      expect(
        find.byKey(const ValueKey('dietitian_meal_adherence_summary')),
        findsOneWidget,
      );
      expect(find.text('50%'), findsOneWidget);
      final progress = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('dietitian_meal_adherence_progress')),
      );
      expect(progress.value, 0.5);
      expect(find.text('Reported meals: 4'), findsOneWidget);
      expect(find.text('Pending meals: 1'), findsOneWidget);
      expect(find.text('Scheduled meals: 5'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);
      expect(find.text('Plan v3'), findsWidgets);
      expect(find.text('Plan Day 5'), findsOneWidget);

      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Scheduled 07:30'), findsOneWidget);
      expect(find.text('Followed'), findsOneWidget);
      expect(find.text('Partly followed'), findsOneWidget);
      expect(find.text('Replaced'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Client note: Ate all'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('dietitian_meal_photo_meal-0')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dietitian_meal_meal-4')),
          matching: find.text('Skipped'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dietitian_meal_meal-4')),
          matching: find.text('Pending'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Edit history (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Partly followed -> Followed'), findsOneWidget);
      expect(find.text('Note: Half -> Ate all'), findsOneWidget);
      expect(find.text('Photo updated'), findsOneWidget);
    },
  );

  testWidgets(
    "Given an in-progress day, when adherence is scored, then pending meals are excluded from the score",
    (tester) async {
      final api = DietitianApi(
        mealAdherenceByDate: {
          today: dayJson(
            date: today,
            reported: 1,
            pending: 1,
            meals: [
              _loggedMealJson('meal-0', 'Breakfast', 'followed'),
              mealAdherenceItemJson(
                key: 'meal-1',
                name: 'Lunch',
                planId: 'plan-1',
                planVersion: 3,
              ),
            ],
          ),
        },
      );
      await _pumpSection(tester, api);

      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Reported meals: 1'), findsOneWidget);
      expect(find.text('Pending meals: 1'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);
      expect(
        find.text(
          'Based on reported meals; pending meals are not counted as skipped.',
        ),
        findsOneWidget,
      );
      expect(find.text('Skipped'), findsNothing);
    },
  );

  testWidgets(
    "Given a completed day, when adherence is scored, then every scheduled meal scores once",
    (tester) async {
      final api = DietitianApi(
        mealAdherenceByDate: {
          today: dayJson(
            date: today,
            reported: 2,
            meals: [
              _loggedMealJson('meal-0', 'Breakfast', 'followed'),
              _loggedMealJson('meal-1', 'Lunch', 'partly_followed'),
            ],
          ),
        },
      );
      await _pumpSection(tester, api);

      expect(find.text('75%'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Reported meals: 2'), findsOneWidget);
      expect(find.text('Pending meals: 0'), findsOneWidget);
      expect(
        find.text('All scheduled meals have been reported.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given a loaded day, when the user moves to previous dates, then cached reads are reused",
    (tester) async {
      final api = DietitianApi(
        mealAdherenceByDate: {
          today: dayJson(
            date: today,
            reported: 1,
            meals: [_loggedMealJson('meal-0', 'Today breakfast', 'followed')],
          ),
          yesterday: dayJson(
            date: yesterday,
            reported: 1,
            meals: [
              _loggedMealJson(
                'meal-0',
                'Yesterday breakfast',
                'skipped',
                planVersion: 2,
              ),
            ],
            selectedPlan: const {
              'id': 'plan-1',
              'version': 2,
              'title': 'Earlier plan',
              'status': 'published',
            },
          ),
        },
      );
      await _pumpSection(tester, api);

      expect(find.text('Today breakfast'), findsOneWidget);
      expect(api.mealAdherenceDates, [null]);

      await tester.tap(
        find.byKey(const ValueKey('dietitian_meal_adherence_previous')),
      );
      await tester.pumpAndSettle();
      expect(api.mealAdherenceDates, [null, yesterday]);
      expect(find.text('Yesterday breakfast'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      expect(find.text('Plan v2'), findsWidgets);

      await tester.tap(
        find.byKey(const ValueKey('dietitian_meal_adherence_next')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Today breakfast'), findsOneWidget);
      // Returning to an already loaded date uses the per-visit cache.
      expect(api.mealAdherenceDates, [null, yesterday]);
    },
  );

  testWidgets(
    "Given a dietitian day view, when it loads, then loading shows and then the day summary shows",
    (tester) async {
      final gate = Completer<void>();
      final api = DietitianApi(
        mealAdherenceGate: gate,
        mealAdherenceByDate: {
          today: dayJson(
            date: today,
            reported: 1,
            meals: [_loggedMealJson('meal-0', 'Breakfast', 'followed')],
          ),
        },
      );
      await _pumpSection(tester, api, settle: false);
      expect(
        find.byKey(const ValueKey('dietitian_meal_adherence_loading')),
        findsOneWidget,
      );
      expect(find.text('Loading meal adherence'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Breakfast'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a day with no scheduled meals, when the day view loads, then an empty state is shown",
    (tester) async {
      final api = DietitianApi();
      await _pumpSection(tester, api);

      expect(
        find.byKey(const ValueKey('dietitian_meal_adherence_empty')),
        findsOneWidget,
      );
      expect(find.text('No meals scheduled'), findsOneWidget);
      expect(find.text('50%'), findsNothing);
    },
  );

  testWidgets(
    "Given sharing is denied or another permission is denied, when the error shows, then sharing denial is distinguished from other denials",
    (tester) async {
      await _pumpSection(
        tester,
        DietitianApi(
          mealAdherenceError: const AuthorizationRequestFailure(
            'Meal adherence is private.',
            host: 'api.fitnep.test',
            type: DioExceptionType.badResponse,
            statusCode: 403,
            apiCode: 'meal-adherence-sharing-required',
          ),
        ),
      );
      expect(
        find.byKey(
          const ValueKey('dietitian_meal_adherence_permission_denied'),
        ),
        findsOneWidget,
      );
      expect(find.text('Meal adherence not shared'), findsOneWidget);
      expect(
        find.textContaining('Share meal adherence in Privacy preferences'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given an unassigned dietitian or an exclusion, when access is checked, then permission denied is shown",
    (tester) async {
      await _pumpSection(
        tester,
        DietitianApi(
          mealAdherenceError: const AuthorizationRequestFailure(
            'Only the assigned care team can access these records.',
            host: 'api.fitnep.test',
            type: DioExceptionType.badResponse,
            statusCode: 403,
          ),
        ),
      );
      expect(find.text('Meal adherence unavailable'), findsOneWidget);
      expect(
        find.textContaining('Only the assigned care team'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given a 401 response, when the day view loads, then a session-ended state is shown",
    (tester) async {
      await _pumpSection(
        tester,
        DietitianApi(
          mealAdherenceError: const AuthorizationRequestFailure(
            'Session ended.',
            host: 'api.fitnep.test',
            type: DioExceptionType.badResponse,
            statusCode: 401,
          ),
        ),
      );
      expect(find.text('Session ended'), findsOneWidget);
      expect(find.textContaining('Please sign in again.'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a read fails, when the day view loads, then a retryable error state is shown",
    (tester) async {
      final api = DietitianApi(failedMealAdherenceLoads: 1);
      await _pumpSection(tester, api);

      expect(
        find.byKey(const ValueKey('dietitian_meal_adherence_error')),
        findsOneWidget,
      );
      expect(find.text('Could not load meal adherence'), findsOneWidget);
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.text('No meals scheduled'), findsOneWidget);
      expect(api.mealAdherenceDates.length, 2);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the dietitian meal view in $mode at 320px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        final api = DietitianApi(
          mealAdherenceByDate: {
            today: dayJson(
              date: today,
              reported: 2,
              pending: 1,
              meals: [
                _loggedMealJson(
                  'meal-0',
                  'A very long breakfast meal name that wraps',
                  'partly_followed',
                  scheduledTime: '07:30',
                  note: 'A long client note that should wrap across lines.',
                  history: [
                    {
                      'previous_status': 'skipped',
                      'updated_status': 'partly_followed',
                      'previous_note': null,
                      'updated_note':
                          'A long client note that should wrap across lines.',
                      'previous_photo_url': null,
                      'updated_photo_url': null,
                      'edited_at': '2026-12-17T03:15:00Z',
                    },
                  ],
                ),
                _loggedMealJson('meal-1', 'Lunch', 'followed'),
                mealAdherenceItemJson(
                  key: 'meal-2',
                  name: 'Pending dinner',
                  planId: 'plan-1',
                  planVersion: 3,
                ),
              ],
            ),
          },
        );
        await _pumpSection(
          tester,
          api,
          mode: mode,
          textScale: 2,
          size: const Size(320, 720),
        );
        expect(tester.takeException(), isNull);
        await tester.fling(
          find.byType(Scrollable).first,
          const Offset(0, -1200),
          3000,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Map<String, dynamic> _loggedMealJson(
  String key,
  String name,
  String status, {
  int planVersion = 3,
  String? scheduledTime,
  String? note,
  String? photoUrl,
  List<Map<String, dynamic>> history = const [],
}) => mealAdherenceItemJson(
  key: key,
  name: name,
  planId: 'plan-1',
  planVersion: planVersion,
  scheduledTime: scheduledTime,
  trackingState: 'logged',
  adherenceStatus: status,
  note: note,
  photoUrl: photoUrl,
  loggedAt: '2026-12-17T02:00:00Z',
  updatedAt: '2026-12-17T03:15:00Z',
  history: history,
);

String _shift(String date, int days) {
  final value = DateTime.parse('${date}T00:00:00Z').add(Duration(days: days));
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}-${two(value.month)}-${two(value.day)}';
}

Future<ProviderContainer> _pumpSection(
  WidgetTester tester,
  DietitianApi api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size size = const Size(800, 1400),
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: DietitianMealAdherenceSection(clientId: 'client-1'),
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
  return container;
}
