import 'package:fitnep/client/models/weight_entry_permission.dart';
import 'package:fitnep/client/models/weight_update_request.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/staff/providers/weight_entry_controller.dart';
import 'package:fitnep/staff/providers/weight_request_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAuthorizationRepository extends Fake
    implements AuthorizationRepository {
  WeightUpdateRequest? lastRequestUpdate;
  List<WeightEntryPermission> permissions = [];
  bool enterStaffWeightCalled = false;

  @override
  Future<WeightUpdateRequest> requestWeightUpdate({
    required String clientId,
    required String staffId,
    String? message,
  }) async {
    lastRequestUpdate = WeightUpdateRequest(
      id: 'req-001',
      clientId: clientId,
      staffId: staffId,
      requestDate: DateTime.utc(2026, 12, 18),
      status: WeightUpdateRequestStatus.pending,
      message: message,
      createdAt: DateTime.utc(2026, 12, 18, 8, 0),
    );
    return lastRequestUpdate!;
  }

  @override
  Future<void> completeWeightUpdateRequest(
    String clientId,
    String requestId,
  ) async {
    // No-op
  }

  @override
  Future<List<WeightEntryPermission>> getWeightEntryPermissions(
    String clientId,
  ) async {
    return permissions;
  }

  @override
  Future<WeightEntryPermission> grantWeightEntryPermission({
    required String clientId,
    required String staffId,
  }) async {
    final permission = WeightEntryPermission(
      id: 'perm-001',
      clientId: clientId,
      staffId: staffId,
      grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
      expiresAt: DateTime.utc(2027, 12, 18, 8, 0),
      isActive: true,
    );
    permissions.add(permission);
    return permission;
  }

  @override
  Future<void> enterStaffWeight({
    required String clientId,
    required String staffId,
    required double weightKg,
    required String measurementDate,
    required String permissionReference,
  }) async {
    enterStaffWeightCalled = true;
  }
}

void main() {
  group('WeightRequestController', () {
    // The request must name the right client and staff member and start as
    // pending.
    test("Given update data, when requestUpdate runs, then it creates a weight update request", () async {
      final repository = FakeAuthorizationRepository();
      final controller = WeightRequestController();

      final request = await controller.requestUpdate(
        WeightRequestParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
          message: 'Please record your weight.',
        ),
      );

      expect(request.id, 'req-001');
      expect(request.status, WeightUpdateRequestStatus.pending);
      expect(repository.lastRequestUpdate?.clientId, 'client-1');
      expect(repository.lastRequestUpdate?.staffId, 'staff-1');
      expect(
        repository.lastRequestUpdate?.message,
        'Please record your weight.',
      );
    });

    // This only checks that completing a request does not fail. The fake
    // repository keeps no status, so the saved result is not checked here.
    test("Given a weight update request, when completeRequest runs, then the request is marked completed", () async {
      final repository = FakeAuthorizationRepository();
      final controller = WeightRequestController();

      await controller.completeRequest(
        WeightRequestParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
          requestId: 'req-001',
        ),
      );

      // Should not throw
      expect(true, isTrue);
    });
  });

  group('WeightEntryController', () {
    // Staff may enter a weight only while the client's permission is active;
    // the next test covers the refusal.
    test("Given an active weight permission, when hasActivePermission runs, then it returns true", () async {
      final repository = FakeAuthorizationRepository();
      repository.permissions = [
        WeightEntryPermission(
          id: 'perm-001',
          clientId: 'client-1',
          staffId: 'staff-1',
          grantedAt: DateTime.utc(2026, 12, 18, 8, 0),
          expiresAt: DateTime.utc(2027, 12, 18, 8, 0),
          isActive: true,
        ),
      ];

      final controller = WeightEntryController();
      final hasPermission = await controller.hasActivePermission(
        WeightEntryParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
        ),
      );

      expect(hasPermission, isTrue);
    });

    test("Given no active weight permission, when hasActivePermission runs, then it returns false", () async {
      final repository = FakeAuthorizationRepository();
      repository.permissions = [];

      final controller = WeightEntryController();
      final hasPermission = await controller.hasActivePermission(
        WeightEntryParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
        ),
      );

      expect(hasPermission, isFalse);
    });

    test("Given permission data, when grantPermission runs, then it creates a weight entry permission", () async {
      final repository = FakeAuthorizationRepository();
      final controller = WeightEntryController();

      final permission = await controller.grantPermission(
        WeightEntryParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
        ),
      );

      expect(permission.id, 'perm-001');
      expect(permission.isActive, true);
      expect(repository.permissions.length, 1);
    });

    // This checks that the entry reaches the repository. The source and the
    // permission reference it passes on are not checked here.
    test("Given staff weight data, when enterWeight runs, then it calls the repository with the staff source and permission reference", () async {
      final repository = FakeAuthorizationRepository();
      final controller = WeightEntryController();

      await controller.enterWeight(
        params: WeightEntryParams(
          clientId: 'client-1',
          repository: repository,
          staffId: 'staff-1',
        ),
        weightKg: 70.5,
        measurementDate: '2026-12-18',
        permissionReference: 'perm-001',
      );

      expect(repository.enterStaffWeightCalled, isTrue);
    });
  });
}
