import 'dart:async';
import 'dart:typed_data';

import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/repo/client/meal_photo_queue_store.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/viewmodel/client/meal_photo_queue_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _client = 'client-1';
final _provider = mealPhotoQueueControllerProvider(_client);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    "Given an offline meal photo upload, when the app restarts, then the upload is restored with the same ID and bytes",
    () async {
      final repository = _Uploads();
      final firstRun = _container(repository);
      firstRun.read(connectionStatusProvider.notifier).reportFailure();
      final upload = _photo();
      final firstQueue = firstRun.read(_provider.notifier);
      await Future.wait([
        firstQueue.submit(upload, 'Lunch'),
        firstQueue.submit(upload, 'Lunch'),
      ]);
      expect(repository.requests, isEmpty);
      expect(firstRun.read(_provider).requireValue.entries, hasLength(1));
      firstRun.dispose();

      final nextRun = _container(repository);
      addTearDown(nextRun.dispose);
      expect(
        (await nextRun
            .read(mealPhotoQueueStoreProvider)
            .read('another-client')),
        isEmpty,
      );
      final restored = (await nextRun.read(_provider.future))
          .entries
          .single
          .upload;
      expect(restored.id, upload.id);
      expect(restored.meal, upload.meal);
      expect(restored.bytes, upload.bytes);

      final queue = nextRun.read(_provider.notifier);
      final flush = queue.flush();
      final retry = queue.send(restored.id);
      final started = await repository.started.future;
      expect(started.$1, _client);
      expect(started.$2.id, upload.id);
      await queue.remove(restored.id);
      expect(nextRun.read(_provider).requireValue.entries, hasLength(1));
      repository.succeed(started.$2);
      await Future.wait([flush, retry]);
      expect(repository.requests, hasLength(1));
      expect(await MealPhotoQueueStore().read(_client), isEmpty);
    },
  );

  test("Given a meal photo upload, when it is queued before the first send, then it is stored and automatic retries are blocked after a consent denial", () async {
    final repository = _Uploads();
    final container = _container(repository);
    addTearDown(container.dispose);
    final upload = _photo();
    final queue = container.read(_provider.notifier);
    final submission = queue.submit(upload, 'Lunch');
    final outcome = expectLater(submission, throwsA(isA<MealPhotoFailure>()));
    await repository.started.future;
    expect(
      (await MealPhotoQueueStore().read(_client)).single.upload.id,
      upload.id,
    );
    repository.reply.completeError(
      const MealPhotoFailure(
        MealPhotoFailureKind.sharingRequired,
        'Enable Share meal photos in Privacy preferences.',
      ),
    );
    await outcome;

    expect(
      (await MealPhotoQueueStore().read(_client)).single.blockedMessage,
      contains('Enable Share meal photos'),
    );
    await queue.flush();
    expect(repository.requests, hasLength(1));
    repository.immediateFailure = const MealPhotoFailure(
      MealPhotoFailureKind.connection,
      'Offline',
    );
    await expectLater(
      queue.send(upload.id),
      throwsA(same(repository.immediateFailure)),
    );
    expect(
      (await MealPhotoQueueStore().read(_client)).single.blockedMessage,
      isNull,
    );
    expect(repository.requests.last.$2.id, upload.id);
    await queue.remove(upload.id);
    expect(await MealPhotoQueueStore().read(_client), isEmpty);
  });

  testWidgets(
    "Given an upload blocked after a consent denial, when the user retries explicitly offline, then the original photo is unblocked for automatic sync",
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final upload = _photo();
      await MealPhotoQueueStore().update(
        _client,
        (_) => [
          (
            upload: upload,
            mealName: 'Lunch',
            blockedMessage: 'Sharing disabled',
          ),
        ],
      );
      final repository = _Uploads();
      final container = _container(repository);
      try {
        final connection = container.read(connectionStatusProvider.notifier);
        connection.reportFailure();
        container.listen(mealPhotoQueueSyncProvider(_client), (_, _) {});
        await tester.pump();
        await container.read(_provider.notifier).submit(upload, 'Lunch');
        expect(
          (await MealPhotoQueueStore().read(_client)).single.blockedMessage,
          isNull,
        );
        expect(repository.requests, isEmpty);
        connection.reportSuccess();
        await tester.pump();
        expect(repository.requests.single.$2.id, upload.id);
        repository.succeed(upload);
        await tester.pump();
        expect(await MealPhotoQueueStore().read(_client), isEmpty);
      } finally {
        container.dispose();
      }
    },
  );

  testWidgets(
    "Given waiting meal photos and an open signed-in app, when connectivity returns, then the photos are flushed",
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final repository = _Uploads();
      final container = _container(repository);
      try {
        final connection = container.read(connectionStatusProvider.notifier);
        connection.reportFailure();
        container.listen(mealPhotoQueueSyncProvider(_client), (_, _) {});
        await tester.pump();
        final queue = container.read(_provider.notifier);
        final upload = _photo();
        await queue.submit(upload, 'Lunch');
        expect(repository.requests, isEmpty);

        connection.reportSuccess();
        await tester.pump();
        expect(repository.requests.single.$2.id, upload.id);
        repository.succeed(upload);
        await tester.pump();
        expect(container.read(_provider).requireValue.entries, isEmpty);
      } finally {
        container.dispose();
      }
    },
  );
}

ProviderContainer _container(_Uploads repository) {
  final container = ProviderContainer(
    overrides: [mealPhotoRepositoryProvider.overrideWithValue(repository)],
  );
  container.listen(_provider, (_, _) {});
  return container;
}

MealPhotoUpload _photo() => MealPhotoUpload(
  meal: (
    planId: 'plan-1',
    planVersion: 2,
    scheduledDate: '2026-12-10',
    mealKey: 'meal-1',
  ),
  bytes: Uint8List.fromList([0xff, 0xd8, 0xff]),
);

class _Uploads extends Fake implements MealPhotoRepository {
  final requests = <(String, MealPhotoUpload)>[];
  final started = Completer<(String, MealPhotoUpload)>();
  final reply = Completer<MealPhoto>();
  MealPhotoFailure? immediateFailure;

  @override
  Future<MealPhoto> upload(String clientId, MealPhotoUpload upload) {
    requests.add((clientId, upload));
    if (immediateFailure case final failure?) return Future.error(failure);
    if (!started.isCompleted) started.complete((clientId, upload));
    return reply.future;
  }

  void succeed(MealPhotoUpload draft) {
    reply.complete(
      MealPhoto.fromJson({
        'id': 'photo-1',
        'recorded_at': '2026-12-10T06:15:00Z',
        'details': {
          'content_type': draft.format.contentType,
          ...draft.meal.toJson(),
        },
      }),
    );
  }
}
