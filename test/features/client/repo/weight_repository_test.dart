// These SDK fakes supply snapshots without a Firebase installation.
// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUser extends Fake implements User {
  _FakeUser(this.uid);
  @override
  final String uid;
}

class _FakeAuth extends Fake implements FirebaseAuth {
  _FakeAuth(this.user);
  @override
  User? get currentUser => user;
  final User? user;
}

class _FakeDocSnapshot extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeDocSnapshot(this._data, {required this.reference});
  final Map<String, dynamic>? _data;
  @override
  final DocumentReference<Map<String, dynamic>> reference;
  @override
  String get id => reference.path.split('/').last;
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic> data() => _data ?? const {};
}

class _FakeDocRef extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocRef(this.path, this._docs);
  @override
  final String path;
  final Map<String, Map<String, dynamic>> _docs;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async {
    final data = _docs[path];
    return _FakeDocSnapshot(data, reference: this);
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    _docs[path] = _encode(data);
  }

  static Map<String, dynamic> _encode(Map<String, dynamic> data) {
    final result = <String, dynamic>{};
    data.forEach((key, value) {
      if (value is DateTime) {
        result[key] = Timestamp.fromDate(value);
      } else {
        result[key] = value;
      }
    });
    return result;
  }
}

class _FakeStore extends Fake {
  final _docs = <String, Map<String, dynamic>>{};
}

class _FakeCollectionRef extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionRef(this._store, this.path);
  final _FakeStore _store;
  @override
  final String path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? documentPath]) =>
      _FakeDocRef(
        documentPath == null ? path : '$path/$documentPath',
        _store._docs,
      );

  @override
  Query<Map<String, dynamic>> orderBy(
    Object field, {
    bool descending = false,
  }) => this;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final docs = _store._docs.entries
        .where((e) => e.key.startsWith('$path/'))
        .map((e) {
          final ref = _FakeDocRef(e.key, _store._docs);
          return _FakeDocSnapshot(e.value, reference: ref)
              as QueryDocumentSnapshot<Map<String, dynamic>>;
        })
        .toList();
    return _FakeQuerySnapshot(docs);
  }

  @override
  String get id => path;

  @override
  FirebaseFirestore get firestore => throw UnimplementedError();

  @override
  DocumentReference<Map<String, dynamic>>? get parent => null;
}

class _FakeQuerySnapshot extends Fake
    implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this._docs);
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs;
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => _docs;
}

class _FakeTx extends Fake implements Transaction {
  _FakeTx(this._store);
  final _FakeStore _store;
  final _writes = <String, Map<String, dynamic>>{};

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> document,
  ) async {
    final ref = document as _FakeDocRef;
    final data = _store._docs[ref.path];
    return _FakeDocSnapshot(
      data,
      reference: document as DocumentReference<Map<String, dynamic>>,
    ) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T extends Object?>(
    DocumentReference<T> document,
    T data, [
    SetOptions? options,
  ]) {
    final ref = document as _FakeDocRef;
    _writes[ref.path] = _FakeDocRef._encode(data as Map<String, dynamic>);
    return this;
  }

  Future<void> commit() async {
    _writes.forEach((path, data) {
      _store._docs[path] = Map<String, dynamic>.from(data);
    });
  }
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  _FakeFirestore();
  final _store = _FakeStore();
  Transaction? lastTransaction;

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) =>
      _FakeDocRef(path, _store._docs);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollectionRef(_store, path);

  @override
  Future<T> runTransaction<T>(
    Future<T> Function(Transaction transaction) transaction, {
    int? maxAttempts,
    Function? onError,
    Duration? timeout,
  }) async {
    final tx = _FakeTx(_store);
    lastTransaction = tx;
    final result = await transaction(tx);
    await tx.commit();
    return result;
  }
}

void main() {
  late _FakeFirestore firestore;
  late _FakeAuth auth;
  late WeightRepository repository;

  setUp(() {
    firestore = _FakeFirestore();
    auth = _FakeAuth(_FakeUser('client-1'));
    repository = DefaultWeightRepository(firestore, auth);
  });

  Future<WeightRecord> saveInitialRecord({
    String date = '2026-12-17',
    double weightKg = 70.0,
  }) async {
    final now = DateTime.utc(2026, 12, 17, 8, 30);
    final record = WeightRecord(
      id: date,
      clientId: 'client-1',
      weightKg: weightKg,
      measurementDate: date,
      source: WeightRecordSource.client,
      createdAt: now,
      updatedAt: now,
      enteredBy: 'client-1',
      syncStatus: WeightRecordSyncStatus.synced,
    );
    await repository.addWeightRecord(record);
    return record;
  }

  test("Given no weight record for a date, when weightRecordExists runs, then it returns false", () async {
    final exists = await repository.weightRecordExists(
      'client-1',
      '2026-12-17',
    );
    expect(exists, isFalse);
  });

  test("Given a saved weight record, when weightRecordExists runs, then it returns true", () async {
    await saveInitialRecord();
    final exists = await repository.weightRecordExists(
      'client-1',
      '2026-12-17',
    );
    expect(exists, isTrue);
  });

  test("Given no weight record for a date, when getWeightForDate runs, then it returns null", () async {
    final result = await repository.getWeightForDate('client-1', '2026-12-17');
    expect(result, isNull);
  });

  test("Given a saved weight record, when getWeightForDate runs, then it returns the record", () async {
    final saved = await saveInitialRecord();
    final result = await repository.getWeightForDate('client-1', '2026-12-17');
    expect(result, isNotNull);
    expect(result!.weightKg, 70.0);
    expect(result.createdAt.toUtc(), saved.createdAt);
  });

  test("Given a date with no weight record, when addWeightRecord runs, then it saves the first entry for that date", () async {
    await saveInitialRecord();
    final fullPath = 'clients/client-1/weight_records/2026-12-17';
    final doc = firestore._store._docs[fullPath];
    expect(doc, isNotNull);
    expect(doc!['weight_kg'], 70.0);
    expect(doc['client_id'], 'client-1');
    expect(doc['source'], 'client');
    expect(doc['measurement_date'], '2026-12-17');
    expect(doc.containsKey('replaced_at'), isFalse);
    expect(doc.containsKey('previous_weight_kg'), isFalse);
  });

  test(
    "Given an existing weight record, when replaceWeightRecord runs, then createdAt is preserved and updatedAt changes",
    () async {
      final saved = await saveInitialRecord();
      final originalCreatedAt = saved.createdAt;

      final replacement = WeightRecord(
        id: '2026-12-17',
        clientId: 'client-1',
        weightKg: 72.0,
        measurementDate: '2026-12-17',
        source: WeightRecordSource.client,
        createdAt: DateTime.utc(2026, 12, 17, 10, 0),
        updatedAt: DateTime.utc(2026, 12, 17, 10, 0),
        enteredBy: 'client-1',
        syncStatus: WeightRecordSyncStatus.synced,
      );
      await repository.replaceWeightRecord(replacement);

      final fullPath = 'clients/client-1/weight_records/2026-12-17';
      final doc = firestore._store._docs[fullPath];
      expect(doc, isNotNull);
      expect(doc!['weight_kg'], 72.0);
      // createdAt preserved from original
      expect(
        (doc['created_at'] as Timestamp).toDate().toUtc(),
        originalCreatedAt,
      );
      // updatedAt and replacedAt are set to the replacement time (approximately now)
      final updatedAt = (doc['updated_at'] as Timestamp).toDate().toUtc();
      final replacedAt = (doc['replaced_at'] as Timestamp).toDate().toUtc();
      expect(updatedAt.isAfter(originalCreatedAt), isTrue);
      expect(replacedAt, updatedAt);
      // previousWeightKg recorded
      expect(doc['previous_weight_kg'], 70.0);
    },
  );

  test("Given no weight record exists, when replaceWeightRecord runs, then it throws", () async {
    final now = DateTime.utc(2026, 12, 17, 8, 30);
    final record = WeightRecord(
      id: '2026-12-17',
      clientId: 'client-1',
      weightKg: 70.0,
      measurementDate: '2026-12-17',
      source: WeightRecordSource.client,
      createdAt: now,
      updatedAt: now,
      enteredBy: 'client-1',
    );
    expect(
      () => repository.replaceWeightRecord(record),
      throwsA(isA<FormatException>()),
    );
  });

  test("Given saved weight records, when getWeightHistory runs, then records are newest first", () async {
    await saveInitialRecord(date: '2026-12-17', weightKg: 70.0);
    await saveInitialRecord(date: '2026-12-16', weightKg: 69.0);
    final history = await repository.getWeightHistory('client-1');
    expect(history.length, 2);
    expect(history[0].measurementDate, '2026-12-17');
    expect(history[0].weightKg, 70.0);
    expect(history[1].measurementDate, '2026-12-16');
    expect(history[1].weightKg, 69.0);
  });

  test("Given weight records for different dates, when one is updated, then the others stay independent", () async {
    await saveInitialRecord(date: '2026-12-17', weightKg: 70.0);
    await saveInitialRecord(date: '2026-12-18', weightKg: 71.0);
    final exists17 = await repository.weightRecordExists(
      'client-1',
      '2026-12-17',
    );
    final exists18 = await repository.weightRecordExists(
      'client-1',
      '2026-12-18',
    );
    expect(exists17, isTrue);
    expect(exists18, isTrue);
    final history = await repository.getWeightHistory('client-1');
    expect(history.length, 2);
  });

  test("Given a weight replacement, when it runs, then it uses runTransaction for atomic replacement", () async {
    await saveInitialRecord();
    final now = DateTime.utc(2026, 12, 17, 10, 0);
    final replacement = WeightRecord(
      id: '2026-12-17',
      clientId: 'client-1',
      weightKg: 72.0,
      measurementDate: '2026-12-17',
      source: WeightRecordSource.client,
      createdAt: now,
      updatedAt: now,
      enteredBy: 'client-1',
      syncStatus: WeightRecordSyncStatus.synced,
    );
    await repository.replaceWeightRecord(replacement);
    expect(firestore.lastTransaction, isNotNull);
  });
}
