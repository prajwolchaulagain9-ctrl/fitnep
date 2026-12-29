import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/client/weight_history.dart';
import 'package:fitnep/viewmodel/client/weight_queue_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/weight_sources.dart';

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

  _syncTest(
    'Given a queued weight, when the app starts, then it is sent and no longer pending',
    MemoryWeightRepository.new,
    [weightRecord(_day, 69)],
    (tester, container, server, store) async {
      expect(server.records[_day]!.weightKg, 69);
      expect(server.records[_day]!.syncStatus, WeightRecordSyncStatus.synced);
      expect(store.entries, isEmpty);
      expect(await _shown(container), (69.0, false));
    },
  );

  _syncTest(
    'Given no queued weight, when the app starts, resumes and reconnects, then nothing is sent and no timer runs',
    MemoryWeightRepository.new,
    const [],
    (tester, container, server, store) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      container.read(connectionStatusProvider.notifier)
        ..reportFailure()
        ..reportSuccess();
      await tester.pump(const Duration(minutes: 5));
      expect(server.requests, isEmpty);
    },
  );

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

  _syncTest(
    'Given a failed sync, when the app is resumed or time passes, then the weight stays queued until the server confirms it',
    () => MemoryWeightRepository()..error = unavailable,
    [weightRecord('2026-12-14', 70), weightRecord(_day, 69)],
    (tester, container, server, store) async {
      // Without a connection the second weight is not tried as well.
      expect(server.requests, ['read 2026-12-14']);
      expect(store.entries, hasLength(2));
      expect(store.entries.first.lastError, isNull);

      // Nothing is sent from the background.
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 90));
      expect(server.requests, hasLength(1));
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(server.requests, hasLength(2));
      expect(store.entries, hasLength(2));

      server.error = null;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(server.records.keys, ['2026-12-14', _day]);
      expect(store.entries, isEmpty);
    },
  );

  _syncTest(
    'Given a sync in progress, when more triggers arrive, then the weight is sent only once',
    () => MemoryWeightRepository()..gate = Completer<void>(),
    [weightRecord(_day, 69)],
    (tester, container, server, store) async {
      final controller = container.read(_queue.notifier);
      final first = controller.flush();
      expect(identical(first, controller.flush()), isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      container.read(connectionStatusProvider.notifier)
        ..reportFailure()
        ..reportSuccess();
      await tester.pump();
      expect(container.read(_queue).requireValue.sending, {_day});
      // Not confirmed yet, so it is still stored.
      expect(store.entries, hasLength(1));
      server.gate!.complete();
      await first;
      expect(server.requests, ['read $_day', 'add $_day']);
      expect(store.entries, isEmpty);
      expect(container.read(_queue).requireValue.sending, isEmpty);
    },
  );

  _syncTest(
    'Given a server that never answers, when the time limit passes, then the weight is kept and sent later',
    () => MemoryWeightRepository()..gate = Completer<void>(),
    [weightRecord(_day, 69)],
    (tester, container, server, store) async {
      await tester.pump(weightSyncTimeout);
      expect(store.entries, hasLength(1));
      server.gate = null;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(server.records[_day]!.weightKg, 69);
      expect(store.entries, isEmpty);
    },
  );

  for (final error in [
    FirebaseAuthException(code: 'user-token-expired'),
    _firestoreError('unauthenticated'),
  ]) {
    _syncTest(
      'Given an expired sign-in (${error.code}), when it works again, then the kept weight is sent',
      () => MemoryWeightRepository()..saveError = error,
      [weightRecord(_day, 69)],
      (tester, container, server, store) async {
        expect(store.entries.single.lastError, isNull);
        expect(await _shown(container), (69.0, true));
        server.saveError = null;
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
        expect(store.entries, isEmpty);
        expect(await _shown(container), (69.0, false));
      },
    );
  }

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

  test('Given a refused weight, when others wait too, then they are sent, and the refused one is kept, marked and tried again later', () async {
    final server = _RefusesOneDay(_day);
    final store = MemoryWeightQueueStore([
      weightRecord(_day, 69),
      weightRecord('2026-12-14', 70),
    ]);
    final container = _container(server, store);
    addTearDown(container.dispose);
    container.listen(_queue, (_, _) {});
    await container.read(_queue.future);
    final controller = container.read(_queue.notifier);
    for (var attempt = 0; attempt < 5; attempt++) {
      await controller.flush();
    }
    expect(server.records.keys, ['2026-12-14']);
    // Waiting before the next attempt: refused once, not five times.
    expect(server.requests.where((r) => r == 'add $_day'), hasLength(1));
    final kept = store.entries.single;
    expect((kept.lastError, kept.retryCount), ('permission-denied', 1));
    final history = await container.read(weightHistoryProvider(_client).future);
    expect(history.first.lastError, 'permission-denied');

    // However often it was refused, a new start of the app tries again.
    store.entries = [kept.copyWith(retryCount: 9)];
    server.refused = null;
    final restarted = _container(server, store);
    addTearDown(restarted.dispose);
    restarted.listen(_queue, (_, _) {});
    await restarted.read(_queue.future);
    await restarted.read(_queue.notifier).flush();
    expect(server.records[_day]!.weightKg, 69);
    expect(store.entries, isEmpty);
  });

  _syncTest(
    'Given a newer weight on the server, when the queue syncs, then the server weight stays and is shown',
    () => MemoryWeightRepository([
      weightRecord(_day, 70, savedAt: DateTime.utc(2026, 12, 15, 9)),
    ]),
    [weightRecord(_day, 69, savedAt: DateTime.utc(2026, 12, 15, 4))],
    (tester, container, server, store) async {
      expect(server.requests, ['read $_day']);
      expect(server.records[_day]!.weightKg, 70);
      expect(store.entries, isEmpty);
      expect(await _shown(container), (70.0, false));
    },
  );

  for (final onServer in [false, true]) {
    _syncTest(
      'Given a sync in progress (${onServer ? 'replacing' : 'first of the day'}), when the client corrects that weight, then the correction is sent too',
      () => MemoryWeightRepository([
        if (onServer)
          weightRecord(_day, 71, savedAt: DateTime.utc(2026, 12, 15, 1)),
      ])..gate = Completer<void>(),
      [weightRecord(_day, 69)],
      (tester, container, server, store) async {
        await container
            .read(_queue.notifier)
            .queue(weightRecord(_day, 68, savedAt: DateTime.now().toUtc()));
        server.gate!.complete();
        await tester.pump();
        expect(server.records[_day]!.weightKg, 69);
        expect(store.entries.single.record.weightKg, 68);
        expect(
          store.entries.single.record.updatedAt.isAfter(
            server.records[_day]!.updatedAt,
          ),
          isTrue,
        );
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
        expect(server.records[_day]!.weightKg, 68);
        expect(store.entries, isEmpty);
      },
    );
  }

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

  testWidgets(
    'Given stored weights that cannot be read, when another is queued, then it fails instead of replacing them',
    (tester) async {
      final storage = _LockedStorage();
      final store = WeightQueueStore(storage);
      final container = _container(MemoryWeightRepository(), store);
      addTearDown(container.dispose);
      container.listen(_queue, (_, _) {});
      await expectLater(
        container.read(_queue.notifier).queue(weightRecord(_day, 69)),
        throwsA(isA<WeightQueueFailure>()),
      );
      expect(storage.writes, 0);
    },
  );
}

class _RefusesOneDay extends MemoryWeightRepository {
  _RefusesOneDay(this.refused);

  String? refused;

  @override
  Future<void> addWeightRecord(WeightRecord record) {
    if (record.measurementDate != refused) return super.addWeightRecord(record);
    requests.add('add ${record.measurementDate}');
    throw _firestoreError('permission-denied');
  }
}

class _LockedStorage extends Fake implements FlutterSecureStorage {
  int writes = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'locked');

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => writes++;
}
