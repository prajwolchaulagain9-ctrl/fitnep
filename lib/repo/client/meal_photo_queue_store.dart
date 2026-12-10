import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../model/client/meal_photo.dart';
import '../../model/client/queued_meal_photo.dart';
import '../../model/shared/app_config.dart';

const maxQueuedMealPhotos = 6;

final mealPhotoQueueStoreProvider = Provider<MealPhotoQueueStore>(
  (ref) => MealPhotoQueueStore(),
);

class MealPhotoQueueStore {
  MealPhotoQueueStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;
  Future<void> _writes = Future.value();

  String _key(String uid) =>
      'fitnep_meal_photo_queue_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  Future<List<QueuedMealPhoto>> read(String uid) async {
    await _writes;
    return _read(uid);
  }

  Future<List<QueuedMealPhoto>> update(
    String uid,
    List<QueuedMealPhoto> Function(List<QueuedMealPhoto>) change,
  ) {
    final operation = _writes.then((_) async {
      final current = await _read(uid);
      final next = change(current);
      if (identical(next, current)) return current;
      try {
        final key = _key(uid);
        if (next.isEmpty) {
          await _storage.delete(key: key);
        } else {
          await _storage.write(
            key: key,
            value: jsonEncode([for (final entry in next) entry.toJson()]),
          );
        }
      } catch (_) {
        throw _storageFailure;
      }
      return List<QueuedMealPhoto>.unmodifiable(next);
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<List<QueuedMealPhoto>> _read(String uid) async {
    try {
      final value = await _storage.read(key: _key(uid));
      if (value == null) return const [];
      final list = jsonDecode(value) as List;
      return List<QueuedMealPhoto>.unmodifiable(
        list.map(queuedMealPhotoFromJson),
      );
    } catch (_) {
      throw _storageFailure;
    }
  }
}

const _storageFailure = MealPhotoFailure(
  MealPhotoFailureKind.queueStorage,
  'Could not update the meal photo queue on this device. Please try again.',
);
