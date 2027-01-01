// On Android use scripts/test-fake-flows.ps1 to disable native Firebase startup.
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/client/screens/client_record_weight_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';

const _client = 'test-client';

Future<WeightRepository> _openForm(WidgetTester tester) async {
  final auth = MockFirebaseAuth(
    signedIn: true,
    mockUser: MockUser(uid: _client),
  );
  final db = FakeFirebaseFirestore();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => context.push('/record'),
              child: const Text('Add measurement'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/record',
        builder: (_, _) => const ClientRecordWeightPage(clientId: _client),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        firestoreProvider.overrideWithValue(db),
        firebaseInitializationProvider.overrideWith(
          (_) => throw StateError('Unexpected Firebase initialization'),
        ),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, 'Add measurement');
  return ProviderScope.containerOf(
    tester.element(find.byType(ClientRecordWeightPage)),
    listen: false,
  ).read(weightRepositoryProvider);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String value) async {
  await tester.enterText(find.byType(TextField), value);
  await _tap(tester, 'Save weight');
}

Future<void> _respondToReplacement(
  WidgetTester tester,
  String value,
  String action,
) async {
  await tester.enterText(find.byType(TextField), value);
  final save = find.text('Save weight');
  await tester.ensureVisible(save);
  await tester.pumpAndSettle();
  await tester.tap(save);

  // The save spinner keeps animating until the dialog is answered.
  final button = find.text(action).hitTestable();
  for (var i = 0; i < 50 && button.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('Replace existing weight?'), findsOneWidget);
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // A typing mistake must not reach the history, and the client can correct it
  // in the open form.
  testWidgets(
    'Given an invalid weight, when the client saves it, then it stays unsaved until corrected',
    (tester) async {
      final repo = await _openForm(tester);
      await _submit(tester, '0');
      expect(find.text('Weight must be greater than zero.'), findsOneWidget);
      expect(await repo.getWeightHistory(_client), isEmpty);

      await _submit(tester, '64.5');
      expect(find.text('Add measurement'), findsOneWidget);
      final saved = (await repo.getWeightHistory(_client)).single;
      expect(saved.weightKg, 64.5);
      expect(saved.enteredBy, _client);
    },
  );

  // There is one weight per day, so replacing it is a decision: Cancel must
  // leave the first value untouched.
  testWidgets(
    'Given a same-day weight, when replacement is cancelled, then the original weight remains',
    (tester) async {
      final repo = await _openForm(tester);
      await _submit(tester, '65');
      await _tap(tester, 'Add measurement');
      await _respondToReplacement(tester, '66', 'Cancel');
      expect(find.text('Save weight'), findsOneWidget);
      final saved = (await repo.getWeightHistory(_client)).single;
      expect(saved.weightKg, 65);
      expect(saved.replacedAt, isNull);
    },
  );

  // A corrected weight keeps its record and the previous value, so the change
  // can still be traced.
  testWidgets(
    'Given a same-day weight, when replacement is confirmed, then one record changes and history remains',
    (tester) async {
      final repo = await _openForm(tester);
      await _submit(tester, '70');
      final original = (await repo.getWeightHistory(_client)).single;
      await _tap(tester, 'Add measurement');
      await _respondToReplacement(tester, '69.5', 'Replace');
      expect(find.text('Add measurement'), findsOneWidget);
      final saved = (await repo.getWeightHistory(_client)).single;
      expect(saved.id, original.id);
      expect(saved.createdAt, original.createdAt);
      expect(saved.weightKg, 69.5);
      expect(saved.previousWeightKg, 70);
      expect(saved.replacedAt, isNotNull);
    },
  );
}
