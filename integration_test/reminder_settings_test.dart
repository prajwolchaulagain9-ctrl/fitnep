import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/notifications/data/reminder_preferences_repository.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/notifications/widgets/notification_settings.dart';
import 'package:fitnep/notifications/providers/meal_reminder_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _uid = 'reminder-client';

Future<void> _openSettings(
  WidgetTester tester,
  FakeFirebaseFirestore db,
) async {
  final auth = MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: _uid));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        firestoreProvider.overrideWithValue(db),
        firebaseInitializationProvider.overrideWith(
          (_) => throw StateError('Unexpected Firebase initialization'),
        ),
        // Never schedule notifications or request permissions on the phone.
        mealReminderSyncProvider.overrideWith((_) async => null),
        weightReminderSyncProvider.overrideWith((_) async => null),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) {
                  final uid = ref.watch(firebaseAuthProvider).currentUser!.uid;
                  return NotificationSettings(
                    uid: uid,
                    preferences: ref.watch(reminderPreferencesProvider(uid)),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Both reminders are stored in one record, so saving one must not overwrite
  // the other.
  testWidgets(
    'Given a weight reminder, when meal reminder time changes, then the weight reminder stays unchanged',
    (tester) async {
      final db = FakeFirebaseFirestore();
      final repo = ReminderPreferencesRepository(db);
      await repo.save(_uid, weightEnabled: true);
      await _openSettings(tester, db);
      expect(find.text('15 minutes before'), findsOneWidget);

      await _tap(tester, 'Meal reminder time');
      await _tap(tester, '30 minutes before');
      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.text('30 minutes before'), findsOneWidget);
      final saved = await repo.readFromServer(_uid);
      expect(saved.mealMinutesBefore, 30);
      expect(saved.weightEnabled, isTrue);
    },
  );

  // The same rule in the other direction.
  testWidgets(
    'Given meal reminder settings, when weight reminders are toggled, then meal settings stay unchanged',
    (tester) async {
      final db = FakeFirebaseFirestore();
      final repo = ReminderPreferencesRepository(db);
      await repo.save(_uid, mealEnabled: true, mealMinutesBefore: 10);
      await _openSettings(tester, db);

      for (final enabled in [true, false]) {
        await _tap(tester, 'Weight update reminders');
        final saved = await repo.readFromServer(_uid);
        expect(saved.weightEnabled, enabled);
        expect(saved.mealEnabled, isTrue);
        expect(saved.mealMinutesBefore, 10);
        expect(find.text('10 minutes before'), findsOneWidget);
      }
    },
  );
}
