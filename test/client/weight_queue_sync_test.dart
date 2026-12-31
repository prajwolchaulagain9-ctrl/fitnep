import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/client/models/client_health_measurements.dart';
import 'package:fitnep/client/models/weight_record.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/client/providers/client_dashboard_providers.dart';
import 'package:fitnep/client/providers/weight_history.dart';
import 'package:fitnep/client/providers/weight_queue_controller.dart';
import 'package:fitnep/shared/data/connection_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/weight_sources.dart';

const _client = 'client-1';
const _day = '2026-12-15';
final _queue = weightQueueControllerProvider(_client);

FirebaseException _firestoreError(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

ProviderContainer _container(
  WeightRepository repository,
  WeightQueueStore store,
) => ProviderContainer(
  retry: (_, _) => null,
  overrides: [
    weightRepositoryProvider.overrideWithValue(repository),
    weightQueueStoreProvider.overrideWithValue(store),
    clientMeasurementHistoryProvider.overrideWith(
      (ref, uid) async => const <MeasurementEntry>[],
    ),
  ],
);

/// Watches the sync like the open app does, then runs [body].
void _syncTest(
  String description,
  MemoryWeightRepository Function() repository,
  List<WeightRecord> queued,
  Future<void> Function(
    WidgetTester tester,
    ProviderContainer container,
    MemoryWeightRepository server,
    MemoryWeightQueueStore store,
  )
  body, {
  bool online = true,
}) => testWidgets(description, (tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final server = repository();
  final store = MemoryWeightQueueStore(queued);
  final container = _container(server, store);
  try {
    if (!online) {
      container.read(connectionStatusProvider.notifier).reportFailure();
    }
    container
      ..listen(weightHistoryProvider(_client), (_, _) {})
      ..listen(weightQueueSyncProvider(_client), (_, _) {});
    await tester.pump();
    await tester.pump();
    await body(tester, container, server, store);
  } finally {
    container.dispose();
  }
});

/// The only weight in the history and whether it is still pending.
Future<(double, bool)> _shown(ProviderContainer container) async {
  final entry = (await container.read(weightHistoryProvider(_client).future))
      .single;
  return (entry.weightKg, entry.isPending);
}

void main() {
  final unavailable = _firestoreError('unavailable');

  // The client sees the weight at once, marked as waiting, and it must not be
  // lost or sent twice.
  _syncTest(
    'Given a weight entered offline, when the connection returns, then it is sent once',
    MemoryWeightRepository.new,
    const [],
    online: false,
    (tester, container, server, store) async {
      await container.read(_queue.notifier).queue(weightRecord(_day, 69));
      container.invalidate(weightHistoryProvider(_client));
      await tester.pump();
      expect(server.requests, isEmpty);
      expect(await _shown(container), (69.0, true));

      container.read(connectionStatusProvider.notifier).reportSuccess();
      await tester.pump();
      expect(server.requests, ['read $_day', 'add $_day']);
      expect(store.entries, isEmpty);
      expect(await _shown(container), (69.0, false));
    },
  );

  // A signed-out account must stop sending, but its waiting weight must still
  // be there at the next sign-in.
  testWidgets(
    'Given a client who signs out while a weight cannot be sent, when they sign in again, then it is sent',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final server = MemoryWeightRepository()..error = unavailable;
      final store = MemoryWeightQueueStore([weightRecord(_day, 69)]);
      final container = _container(server, store);
      try {
        final signedIn = container.listen(
          weightQueueSyncProvider(_client),
          (_, _) {},
        );
        await tester.pump();
        signedIn.close();
        await tester.pump(const Duration(minutes: 5));
        expect(server.requests, hasLength(1));
        expect(store.entries, hasLength(1));

        server.error = null;
        container.listen(weightQueueSyncProvider(_client), (_, _) {});
        await tester.pump();
        await tester.pump();
        expect(server.records[_day]!.weightKg, 69);
        expect(store.entries, isEmpty);
      } finally {
        container.dispose();
      }
    },
  );

  // If the app closed before clearing its queue, the same weight is sent again.
  // It must match the saved one instead of counting as a replacement.
  test('Given an app closed after the server saved the weight, when it starts again, then nothing is written twice', () async {
    final database = FakeFirebaseFirestore();
    final repository = DefaultWeightRepository(
      database,
      MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: _client)),
    );
    final savedAt = DateTime.utc(2026, 12, 15, 4, 1, 2, 345, 678);
    final entry = weightRecord(_day, 69, savedAt: savedAt);
    final document = database.doc('clients/$_client/weight_records/$_day');
    for (var start = 0; start < 2; start++) {
      final store = MemoryWeightQueueStore([entry]);
      final container = _container(repository, store);
      addTearDown(container.dispose);
      container.listen(_queue, (_, _) {});
      await container.read(_queue.future);
      await container.read(_queue.notifier).flush();
      expect(store.entries, isEmpty);
      // Exactly the fields the Firestore rules accept for a new weight.
      expect((await document.get()).data()!.keys.toSet(), {
        'id',
        'client_id',
        'weight_kg',
        'measurement_date',
        'source',
        'created_at',
        'updated_at',
        'entered_by',
        'sync_status',
      });
      expect((await document.get())['sync_status'], 'synced');
    }
  });
}
