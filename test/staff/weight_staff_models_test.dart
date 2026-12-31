import 'package:fitnep/client/models/weight_entry_permission.dart';
import 'package:fitnep/client/models/weight_update_request.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WeightUpdateRequest', () {
    test("Given a staff weight model, when toJson and fromJson run, then the model round-trips", () {
      final request = WeightUpdateRequest(
        id: 'req-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        requestDate: DateTime.utc(2026, 12, 18),
        status: WeightUpdateRequestStatus.pending,
        message: 'Please record your weight.',
        createdAt: DateTime.utc(2026, 12, 18, 8, 0),
        updatedAt: DateTime.utc(2026, 12, 18, 9, 0),
      );

      final json = request.toJson();
      final parsed = WeightUpdateRequest.fromJson(json);

      expect(parsed.id, request.id);
      expect(parsed.clientId, request.clientId);
      expect(parsed.staffId, request.staffId);
      expect(parsed.status, request.status);
      expect(parsed.message, request.message);
      expect(parsed.createdAt, request.createdAt);
      expect(parsed.updatedAt, request.updatedAt);
    });

    test("Given a staff weight model, when toFirestore runs, then id and optional null fields are omitted", () {
      final request = WeightUpdateRequest(
        id: 'req-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        requestDate: DateTime.utc(2026, 12, 18),
        status: WeightUpdateRequestStatus.pending,
        createdAt: DateTime.utc(2026, 12, 18, 8, 0),
      );

      final firestore = request.toFirestore();

      expect(firestore.containsKey('id'), isFalse);
      expect(firestore.containsKey('message'), isFalse);
      expect(firestore['client_id'], 'client-1');
      expect(firestore['staff_id'], 'staff-1');
      expect(firestore['status'], 'pending');
    });

    test("Given a staff weight model, when copyWith runs, then it creates a modified copy", () {
      final request = WeightUpdateRequest(
        id: 'req-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        requestDate: DateTime.utc(2026, 12, 18),
        status: WeightUpdateRequestStatus.pending,
        createdAt: DateTime.utc(2026, 12, 18, 8, 0),
      );

      final updated = request.copyWith(
        status: WeightUpdateRequestStatus.completed,
        updatedAt: DateTime.utc(2026, 12, 18, 10, 0),
      );

      expect(updated.id, request.id);
      expect(updated.status, WeightUpdateRequestStatus.completed);
      expect(updated.updatedAt, DateTime.utc(2026, 12, 18, 10, 0));
      expect(
        request.status,
        WeightUpdateRequestStatus.pending,
      ); // original unchanged
    });

    test("Given a weight status, when its label is read, then it returns the correct label", () {
      expect(WeightUpdateRequestStatus.pending.label, 'Pending');
      expect(WeightUpdateRequestStatus.completed.label, 'Completed');
      expect(WeightUpdateRequestStatus.cancelled.label, 'Cancelled');
    });

    test("Given each weight status value, when fromValue parses it, then all statuses are parsed", () {
      expect(
        WeightUpdateRequestStatusExtension.fromValue('pending'),
        WeightUpdateRequestStatus.pending,
      );
      expect(
        WeightUpdateRequestStatusExtension.fromValue('completed'),
        WeightUpdateRequestStatus.completed,
      );
      expect(
        WeightUpdateRequestStatusExtension.fromValue('cancelled'),
        WeightUpdateRequestStatus.cancelled,
      );
    });

    // An unknown status must not be read as pending or completed.
    test("Given an invalid weight status value, when fromValue parses it, then it throws", () {
      expect(
        () => WeightUpdateRequestStatusExtension.fromValue('invalid'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('WeightEntryPermission', () {
    test("Given a staff permission model, when toJson and fromJson run, then the model round-trips", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        expiresAt: DateTime.utc(2026, 12, 25, 8, 0),
        isActive: true,
      );

      final json = permission.toJson();
      final parsed = WeightEntryPermission.fromJson(json);

      expect(parsed.id, permission.id);
      expect(parsed.clientId, permission.clientId);
      expect(parsed.staffId, permission.staffId);
      expect(parsed.grantedAt, permission.grantedAt);
      expect(parsed.expiresAt, permission.expiresAt);
      expect(parsed.isActive, permission.isActive);
    });

    test("Given a staff permission model, when toFirestore runs, then id and optional null fields are omitted", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        isActive: true,
      );

      final firestore = permission.toFirestore();

      expect(firestore.containsKey('id'), isFalse);
      expect(firestore.containsKey('expires_at'), isFalse);
      expect(firestore.containsKey('revoked_at'), isFalse);
      expect(firestore['client_id'], 'client-1');
      expect(firestore['staff_id'], 'staff-1');
      expect(firestore['is_active'], true);
    });

    // A permission counts only while it is active, not revoked and not expired.
    // This test and the next three cover each case.
    test("Given an active non-expired permission, when isValid is checked, then it returns true", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        expiresAt: DateTime.utc(2027, 12, 18, 8, 0),
        isActive: true,
      );

      expect(permission.isValid, isTrue);
    });

    test("Given an inactive permission, when isValid is checked, then it returns false", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        isActive: false,
      );

      expect(permission.isValid, isFalse);
    });

    test("Given a revoked permission, when isValid is checked, then it returns false", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        isActive: true,
        revokedAt: DateTime.utc(2026, 12, 19, 8, 0),
      );

      expect(permission.isValid, isFalse);
    });

    test("Given an expired permission, when isValid is checked, then it returns false", () {
      final now = DateTime.utc(2026, 12, 18);
      final expired = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: now.subtract(const Duration(days: 1)),
        expiresAt: now.subtract(const Duration(days: 1)),
        isActive: true,
      );
      expect(expired.isValid, isFalse);
    });

    test("Given a staff permission, when copyWith clears expires_at and revoked_at, then both are null", () {
      final permission = WeightEntryPermission(
        id: 'perm-001',
        clientId: 'client-1',
        staffId: 'staff-1',
        grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
        expiresAt: DateTime.utc(2026, 12, 25, 8, 0),
        isActive: true,
      );

      final cleared = permission.copyWith(
        clearExpiresAt: true,
        clearRevokedAt: true,
      );

      expect(cleared.expiresAt, isNull);
      expect(cleared.revokedAt, isNull);
      expect(cleared.isActive, true);
    });
  });
}
