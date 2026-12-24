import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/api_client_provider.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/staff/pages/staff_client_flags_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const date = '2026-12-22';
final instant = DateTime.utc(2026, 12, 22, 6);
final weight = WeightRecord(
  id: date,
  clientId: 'client',
  weightKg: 61,
  measurementDate: date,
  source: WeightRecordSource.client,
  createdAt: instant,
  updatedAt: instant,
  enteredBy: 'client',
);

MockFirebaseAuth signedIn(String uid) =>
    MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: uid));

// Only the HTTP boundary is simulated. No request can reach a network adapter.
// The backend emulator tests cover real deadline, assignment and consent rules.
class _FlagAdapter implements HttpClientAdapter {
  _FlagAdapter(this.db);
  final FakeFirebaseFirestore db;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path != 'staff/client-flags' ||
        options.method != 'GET' ||
        options.extra['account_uid'] != 'staff') {
      throw StateError('Unexpected request');
    }
    final record = await db.doc('clients/client/weight_records/$date').get();
    return ResponseBody.fromString(
      jsonEncode({
        'data': {
          'meal_days': 3,
          'inactive_days': 7,
          'clients': [
            if (!record.exists)
              {
                'id': 'client',
                'name': 'Asha',
                'missing_meals': false,
                'overdue_weight': true,
                'days_inactive': null,
                'can_chat': true,
              },
          ],
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> openFlags(WidgetTester tester, FakeFirebaseFirestore db) async {
  final dio = Dio(BaseOptions(baseUrl: 'https://test.invalid/'))
    ..httpClientAdapter = _FlagAdapter(db);
  final api = ApiClient(
    tokenStorage: TokenStorage(auth: signedIn('staff')),
    dio: dio,
  );
  final router = GoRouter(
    initialLocation: AppRoutes.staffClientFlags,
    routes: [
      GoRoute(
        path: AppRoutes.staffClientFlags,
        builder: (_, _) => const StaffClientFlagsPage(viewerId: 'staff'),
      ),
      GoRoute(
        path: '${AppRoutes.staffChat}/:id',
        builder: (_, state) => Scaffold(
          body: Text(
            'Conversation for ${state.pathParameters['id']} (${state.extra})',
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  addTearDown(() => dio.close(force: true));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Given an overdue weight flag, when the client logs weight and staff refresh, then the flag disappears',
    (tester) async {
      final db = FakeFirebaseFirestore();
      await openFlags(tester, db);
      expect(find.text('Weight update overdue'), findsOneWidget);
      final repo = DefaultWeightRepository(db, signedIn('client'));
      await repo.addWeightRecord(weight);
      expect((await repo.getWeightForDate('client', date))?.weightKg, 61);
      await tester.tap(find.byTooltip('Refresh flags'));
      await tester.pumpAndSettle();
      expect(find.text('No current flags'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
    },
  );

  testWidgets(
    'Given a shared flag, when staff tap Staff Support, then the route receives the flagged client ID and name',
    (tester) async {
      await openFlags(tester, FakeFirebaseFirestore());
      await tester.ensureVisible(find.text('Staff Support'));
      await tester.tap(find.text('Staff Support'));
      await tester.pumpAndSettle();
      expect(find.text('Conversation for client (Asha)'), findsOneWidget);
    },
  );

  testWidgets(
    'Given another signed-in client, when they try to log weight for the flagged client, then the repository rejects the write',
    (tester) async {
      final db = FakeFirebaseFirestore();
      final repo = DefaultWeightRepository(db, signedIn('other'));
      await expectLater(repo.addWeightRecord(weight), throwsFormatException);
      expect(await repo.weightRecordExists('client', date), isFalse);
    },
  );
}
