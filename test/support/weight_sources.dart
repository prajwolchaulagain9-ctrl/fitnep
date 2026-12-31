import 'dart:async';

import 'package:fitnep/client/models/queued_weight_record.dart';
import 'package:fitnep/client/models/weight_record.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;

/// A client-entered weight for one Nepal day, saved at [savedAt].
WeightRecord weightRecord(
  String date,
  double weightKg, {
  DateTime? savedAt,
  String clientId = 'client-1',
}) {
  final at = savedAt ?? DateTime.parse('${date}T06:00:00Z');
  return WeightRecord(
    id: date,
    clientId: clientId,
    weightKg: weightKg,
    measurementDate: date,
    source: WeightRecordSource.client,
    createdAt: at,
    updatedAt: at,
    enteredBy: clientId,
  );
}

/// Recorded weights kept in memory, one per day like Firestore.
class MemoryWeightRepository extends Fake implements WeightRepository {
  MemoryWeightRepository([List<WeightRecord> records = const []]) {
    for (final record in records) {
      this.records[record.measurementDate] = record;
    }
  }

  final records = <String, WeightRecord>{};

  /// Thrown by every read while set.
  Object? error;

  /// Thrown by every save while set.
  Object? saveError;

  /// Holds every save until it completes, while set.
  Completer<void>? gate;

  /// How often the whole history was read.
  int historyReads = 0;

  /// The day of every request a sync sends, reads included.
  final requests = <String>[];

  @override
  Future<List<WeightRecord>> getWeightHistory(String clientId) async {
    historyReads++;
    if (error case final error?) throw error;
    return [...records.values];
  }

  @override
  Future<WeightRecord?> getWeightForDate(String clientId, String date) async {
    requests.add('read $date');
    if (error case final error?) throw error;
    return records[date];
  }

  @override
  Future<bool> weightRecordExists(String clientId, String date) async {
    if (error case final error?) throw error;
    return records.containsKey(date);
  }

  @override
  Future<void> addWeightRecord(WeightRecord record) => _save('add', record);

  @override
  Future<void> replaceWeightRecord(WeightRecord record) =>
      // The server stamps a replacement with the time it was sent.
      _save('replace', record.copyWith(updatedAt: DateTime.now().toUtc()));

  Future<void> _save(String request, WeightRecord record) async {
    requests.add('$request ${record.measurementDate}');
    await gate?.future;
    if (saveError case final error?) throw error;
    records[record.measurementDate] = record;
  }
}

/// The offline queue kept in memory.
class MemoryWeightQueueStore extends Fake implements WeightQueueStore {
  MemoryWeightQueueStore([List<WeightRecord> records = const []])
    : entries = [
        for (final record in records)
          QueuedWeightRecord(record: record, queuedAt: record.updatedAt),
      ];

  List<QueuedWeightRecord> entries;

  @override
  Future<List<QueuedWeightRecord>> read(String uid) async => entries;

  @override
  Future<List<QueuedWeightRecord>> update(
    String uid,
    List<QueuedWeightRecord> Function(List<QueuedWeightRecord>) change,
  ) async => entries = change(entries);
}
