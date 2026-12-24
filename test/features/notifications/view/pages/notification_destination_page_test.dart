import 'package:fitnep/repo/notifications/notification_destination_remote_datasource.dart';
import 'package:fitnep/model/notifications/notification_destination_record.dart';
import 'package:fitnep/model/notifications/notification_destination_record_model.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/repo/notifications/notification_destination_repository.dart';
import 'package:fitnep/viewmodel/notifications/notification_destination_controller.dart';
import 'package:fitnep/view/notifications/pages/notification_destination_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';

import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    "Given a published diet plan notification, when it opens, then portions and totals show",
    (tester) async {
      tester.view.physicalSize = const Size(360, 680);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final record = NotificationDestinationRecordModel.fromJson(
        {
          'id': 'plan-17',
          'title': 'Lunch plan',
          'status': 'published',
          'food_items': [
            {
              'food_id': 'bhat-cooked',
              'name': 'Cooked rice',
              'amount': 150,
              'unit': 'g',
              'slot': {'day': 1, 'meal': 'lunch'},
              'nutrition': {
                'standard_portion_size': 100,
                'calories_kcal': 129,
                'protein_g': 2.5,
                'carbohydrates_g': 29.4,
                'fat_g': 0.17,
              },
            },
            {
              'food_id': 'custom-${'a' * 64}',
              'name': 'Lentil soup',
              'amount': 125.5,
              'unit': 'ml',
              'slot': {'day': 1, 'meal': 'lunch'},
            },
          ],
        },
        type: NotificationType.dietPlan,
        referenceId: 'plan-17',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith((ref) async => null),
            notificationDestinationRepositoryProvider.overrideWithValue(
              _FakeDestinationRepository(record),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const NotificationDestinationPage(
              type: NotificationType.dietPlan,
              referenceId: 'plan-17',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Food portions'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Cooked rice'), findsOneWidget);
      expect(find.widgetWithText(ListTile, '150 g'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Lentil soup'), findsOneWidget);
      expect(
        find.widgetWithText(ListTile, '125.5 ml · Custom'),
        findsOneWidget,
      );
      expect(find.text('193.5 kcal'), findsNWidgets(2));
      expect(find.text('0.26 g fat'), findsNWidgets(2));
      expect(find.text('1 portion excluded'), findsNWidgets(2));
      expect(find.text('Nutrition unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a diet-plan notification, when it opens, then ordered days and quantities show",
    (tester) async {
      final record = NotificationDestinationRecordModel.fromJson(
        {
          'id': 'plan-18',
          'title': '15-day plan',
          'status': 'published',
          'days': [
            {
              'meals': [
                {
                  'title': 'Early morning',
                  'note': 'Warm water first',
                  'items': [
                    {
                      'food_id': 'chiura-taichin',
                      'name': 'Chiura',
                      'amount_text': '50–60 gms',
                      'unit': 'g',
                    },
                  ],
                },
                {
                  'title': 'Breakfast',
                  'items': [
                    {
                      'food_id': 'bhat-cooked',
                      'name': 'Bhat',
                      'amount': 150,
                      'unit': 'g',
                    },
                  ],
                },
              ],
            },
            {
              'meals': [
                {
                  'title': 'Lunch',
                  'items': [
                    {
                      'food_id': 'dudh-cow',
                      'name': 'Dudh',
                      'amount_text': '1 glass',
                      'unit': 'g',
                    },
                  ],
                },
              ],
            },
          ],
        },
        type: NotificationType.dietPlan,
        referenceId: 'plan-18',
      );

      expect(record.catalogueDays, hasLength(2));
      expect(record.planFoods, isEmpty);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith((ref) async => null),
            notificationDestinationRepositoryProvider.overrideWithValue(
              _FakeDestinationRepository(record),
            ),
          ],
          child: const MaterialApp(
            home: NotificationDestinationPage(
              type: NotificationType.dietPlan,
              referenceId: 'plan-18',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Day 1'), findsOneWidget);
      expect(find.text('Day 2'), findsOneWidget);
      expect(find.text('Early morning'), findsOneWidget);
      expect(find.text('Warm water first'), findsOneWidget);
      expect(find.text('Chiura'), findsOneWidget);
      expect(find.text('50–60 gms'), findsOneWidget);
      expect(find.text('Bhat'), findsOneWidget);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('1 glass'), findsOneWidget);
      expect(find.text('Food portions'), findsNothing);
    },
  );

  testWidgets(
    "Given a notification with a referenced record, when the destination page opens, then the record loads and shows",
    (tester) async {
      final repository = _FakeDestinationRepository(
        const NotificationDestinationRecord(
          id: 'task-17',
          title: 'Record weekly weight',
          description: 'Add the latest measurement before Friday.',
          fields: [
            NotificationDestinationField(label: 'Status', value: 'Pending'),
          ],
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationDestinationRepositoryProvider.overrideWithValue(
              repository,
            ),
          ],
          child: const MaterialApp(
            home: NotificationDestinationPage(
              type: NotificationType.task,
              referenceId: 'task-17',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Task details'), findsOneWidget);
      expect(find.text('Record weekly weight'), findsOneWidget);
      expect(find.text('Reference: task-17'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(repository.lastType, NotificationType.task);
      expect(repository.lastReferenceId, 'task-17');
    },
  );

  final errors = <(NotificationDestinationFailure, String, String)>[
    (
      NotificationDestinationFailure.notFound,
      'This task is no longer available. It may have been deleted.',
      'Record not found',
    ),
    (
      NotificationDestinationFailure.forbidden,
      'You do not have permission to view this task.',
      'Access denied',
    ),
    (
      NotificationDestinationFailure.network,
      'Could not load this task. Check your connection and try again.',
      'Could not load details',
    ),
  ];

  for (final testCase in errors) {
    testWidgets(
      "Given ${testCase.$1.name} errors, when the destination page opens, then the errors show without a crash",
      (tester) async {
        final repository = _FakeDestinationRepository.error(
          NotificationDestinationException(testCase.$1, testCase.$2),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              notificationDestinationRepositoryProvider.overrideWithValue(
                repository,
              ),
            ],
            child: const MaterialApp(
              home: NotificationDestinationPage(
                type: NotificationType.task,
                referenceId: 'task-17',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(testCase.$3), findsOneWidget);
        expect(find.text(testCase.$2), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _FakeDestinationRepository implements NotificationDestinationRepository {
  final NotificationDestinationRecord? record;
  final Object? error;
  NotificationType? lastType;
  String? lastReferenceId;

  _FakeDestinationRepository(this.record) : error = null;

  _FakeDestinationRepository.error(this.error) : record = null;

  @override
  Future<NotificationDestinationRecord> getRecord(
    NotificationType type,
    String referenceId,
  ) async {
    lastType = type;
    lastReferenceId = referenceId;
    if (error != null) throw error!;
    return record!;
  }
}
