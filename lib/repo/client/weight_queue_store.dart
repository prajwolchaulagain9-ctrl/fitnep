import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../model/client/queued_weight_record.dart';
import '../../model/shared/app_config.dart';

const maxQueuedWeightRecords = 20;

final weightQueueStoreProvider = Provider<WeightQueueStore>(
  (ref) => WeightQueueStore(),
);

/// Local storage for weight records queued while offline.
///
/// Mirrors the [MealPhotoQueueStore] pattern: entries are persisted to
/// FlutterSecureStorage so they survive app restarts and are synced to
/// Firestore when the connection returns.
class WeightQueueStore {
  WeightQueueStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;
  Future<void> _writes = Future.value();

  String _key(String uid) =>
      'fitnep_weight_queue_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  /// Reads all queued weight records for [uid].
  Future<List<QueuedWeightRecord>> read(String uid) async {
    await _writes;
    return _read(uid);
  }

  /// Atomically replaces the queue for [uid] with the result of [change].
  Future<List<QueuedWeightRecord>> update(
    String uid,
    List<QueuedWeightRecord> Function(List<QueuedWeightRecord>) change,
  ) {
    final operation = _writes.then((_) async {
      final current = await _read(uid, forUpdate: true);
      final next = change(current);
      if (listEquals(next, current)) return current;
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
      return List<QueuedWeightRecord>.unmodifiable(next);
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<List<QueuedWeightRecord>> _read(
    String uid, {
    bool forUpdate = false,
  }) async {
    final String? value;
    try {
      value = await _storage.read(key: _key(uid));
    } catch (_) {
      // Writing now would replace waiting weights that could not be read.
      if (forUpdate) throw _storageFailure;
      return const [];
    }
    try {
      if (value == null) return const [];
      final list = jsonDecode(value) as List;
      return List<QueuedWeightRecord>.unmodifiable(
        list.map((e) => QueuedWeightRecord.fromJson(e as Map<String, dynamic>)),
      );
    } catch (_) {
      return const [];
    }
  }
}

const _storageFailure = WeightQueueFailure(
  WeightQueueFailureKind.storage,
  'Could not save the weight record locally. Please try again.',
);

/// Failure type for weight queue operations.
class WeightQueueFailure implements Exception {
  const WeightQueueFailure(this.kind, this.message);
  final WeightQueueFailureKind kind;
  final String message;
  @override
  String toString() => message;
}

enum WeightQueueFailureKind { storage, sync, conflict }
