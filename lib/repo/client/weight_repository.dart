import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/weight_record.dart';
import '../shared/firebase_providers.dart';

/// Contract for reading and writing a client's weight records.
///
/// Each client may have at most one weight record per Nepal calendar day. The
/// Firestore document id is the measurement date, so the database itself
/// enforces the one-record-per-day rule.
abstract class WeightRepository {
  /// Adds a new weight record. Fails if a record already exists for the
  /// record's calendar day; use [updateWeightRecord] to replace it.
  Future<void> addWeightRecord(WeightRecord record);

  /// Returns all weight records for [clientId], newest first.
  Future<List<WeightRecord>> getWeightHistory(String clientId);

  /// Returns the weight record for [clientId] on [date] (`yyyy-MM-dd`), or
  /// `null` when none exists.
  Future<WeightRecord?> getWeightForDate(String clientId, String date);

  /// Replaces the existing daily record for [record]'s calendar day. Fails
  /// when no record exists for that day.
  ///
  /// The original [WeightRecord.createdAt] is preserved; [updatedAt],
  /// [replacedAt], and [previousWeightKg] are set on the replacement.
  Future<void> replaceWeightRecord(WeightRecord record);

  /// Updates the existing daily record without preserving creation timestamp.
  /// Use [replaceWeightRecord] when the original createdAt must be kept.
  Future<void> updateWeightRecord(WeightRecord record);

  /// Returns `true` when [clientId] already has a weight record for [date]
  /// (`yyyy-MM-dd`).
  Future<bool> weightRecordExists(String clientId, String date);
}

/// Firestore-backed implementation of [WeightRepository].
///
/// Reuses the existing Firebase services from
/// [firebase_providers.dart] (`firestoreProvider` and `firebaseAuthProvider`)
/// and the signed-in client's Firebase UID. No new Firebase service is created.
class DefaultWeightRepository implements WeightRepository {
  DefaultWeightRepository(this._firestore, this._auth);

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  static const _collection = 'weight_records';

  /// `clients/{clientId}/weight_records`
  String _collectionPath(String clientId) =>
      'clients/${Uri.encodeComponent(clientId)}/$_collection';

  /// `clients/{clientId}/weight_records/{date}` where date is `yyyy-MM-dd`.
  DocumentReference<Map<String, dynamic>> _document(
    String clientId,
    String date,
  ) =>
      _firestore
          .collection(_collectionPath(clientId))
          .doc(Uri.encodeComponent(date));

  String? _currentUid() => _auth.currentUser?.uid;

  /// The UID of the authenticated client whose records are being accessed.
  Future<String> _clientUid() async {
    final uid = _currentUid();
    if (uid == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No authenticated client. Please sign in again.',
      );
    }
    return uid;
  }

  @override
  Future<void> addWeightRecord(WeightRecord record) async {
    final clientId = await _clientUid();
    if (clientId != record.clientId) {
      throw const FormatException(
        'The record client id does not match the authenticated client.',
      );
    }

    // A transaction guarantees at most one record per calendar day even when
    // several attempts run at the same time.
    await _firestore.runTransaction<void>(
      (transaction) async {
        final snapshot = await transaction
            .get(_document(record.clientId, record.measurementDate));
        if (snapshot.exists) {
          throw const FormatException(
            'A weight record already exists for this day. '
            'Use updateWeightRecord to replace it.',
          );
        }
        final payload = record.toFirestore()..['id'] = record.id;
        transaction.set(_document(record.clientId, record.measurementDate), payload);
      },
    );
  }

  @override
  Future<List<WeightRecord>> getWeightHistory(String clientId) async {
    final snapshot = await _firestore
        .collection(_collectionPath(clientId))
        .orderBy('measurement_date', descending: true)
        .get();
    return snapshot.docs
        .map((doc) => WeightRecord.fromFirestore(doc))
        .toList(growable: false);
  }

  @override
  Future<WeightRecord?> getWeightForDate(String clientId, String date) async {
    final snapshot = await _document(clientId, date).get();
    if (!snapshot.exists) return null;
    return WeightRecord.fromFirestore(snapshot);
  }

  @override
  Future<void> updateWeightRecord(WeightRecord record) async {
    final clientId = await _clientUid();
    if (clientId != record.clientId) {
      throw const FormatException(
        'The record client id does not match the authenticated client.',
      );
    }
    final ref = _document(record.clientId, record.measurementDate);
    final snapshot = await ref.get();
    if (!snapshot.exists) {
      throw const FormatException(
        'No weight record exists for this day. Use addWeightRecord to create one.',
      );
    }
    final previous = WeightRecord.fromFirestore(snapshot);
    final now = DateTime.now().toUtc();
    final payload = record.toFirestore()
      ..['id'] = record.id
      ..['created_at'] = previous.createdAt
      ..['updated_at'] = now
      ..['replaced_at'] = now
      ..['previous_weight_kg'] = previous.weightKg;
    await ref.set(payload, SetOptions(merge: true));
  }

  @override
  Future<void> replaceWeightRecord(WeightRecord record) async {
    final clientId = await _clientUid();
    if (clientId != record.clientId) {
      throw const FormatException(
        'The record client id does not match the authenticated client.',
      );
    }

    // A transaction guarantees the replacement is atomic: the existing
    // document is read and overwritten in a single operation, preventing
    // race conditions when two saves for the same day happen close together.
    await _firestore.runTransaction<void>(
      (transaction) async {
        final ref = _document(record.clientId, record.measurementDate);
        final snapshot = await transaction.get(ref);
        if (!snapshot.exists) {
          throw const FormatException(
            'No weight record exists for this day. '
            'Use addWeightRecord to create one.',
          );
        }
        final previous = WeightRecord.fromFirestore(snapshot);
        final now = DateTime.now().toUtc();
        final payload = record.toFirestore()
          ..['id'] = record.id
          ..['created_at'] = previous.createdAt
          ..['updated_at'] = now
          ..['replaced_at'] = now
          ..['previous_weight_kg'] = previous.weightKg;
        transaction.set(ref, payload);
      },
    );
  }

  @override
  Future<bool> weightRecordExists(String clientId, String date) async {
    final snapshot = await _document(clientId, date).get();
    return snapshot.exists;
  }
}

final weightRepositoryProvider = Provider<WeightRepository>((ref) {
  final firestore = ref.watch(firestoreProvider);
  final auth = ref.watch(firebaseAuthProvider);
  return DefaultWeightRepository(firestore, auth);
});
