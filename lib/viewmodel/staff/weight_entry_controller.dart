import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/weight_entry_permission.dart';
import '../../repo/authorization/authorization_repository.dart';

/// Parameters for staff weight entry operations.
class WeightEntryParams {
  const WeightEntryParams({
    required this.clientId,
    required this.repository,
    required this.staffId,
  });

  final String clientId;
  final AuthorizationRepository repository;
  final String staffId;
}

/// Controller for staff entering a client's weight with explicit consent.
///
/// Provides functions to check for existing permission, grant permission,
/// and enter a weight on behalf of a client.
class WeightEntryController {
  WeightEntryController();

  /// Returns all active weight entry permissions for [clientId].
  Future<List<WeightEntryPermission>> getPermissions(
    WeightEntryParams params,
  ) async {
    return params.repository.getWeightEntryPermissions(params.clientId);
  }

  /// Grants [staffId] permission to enter [clientId]'s weight.
  ///
  /// Creates a [WeightEntryPermission] via the backend API. Returns the created
  /// permission.
  Future<WeightEntryPermission> grantPermission(
    WeightEntryParams params,
  ) async {
    return params.repository.grantWeightEntryPermission(
      clientId: params.clientId,
      staffId: params.staffId,
    );
  }

  /// Enters a weight on behalf of [clientId], using [permissionReference] as
  /// the client's consent reference.
  ///
  /// Requires an active permission for [staffId] on [clientId].
  Future<void> enterWeight({
    required WeightEntryParams params,
    required double weightKg,
    required String measurementDate,
    required String permissionReference,
  }) async {
    await params.repository.enterStaffWeight(
      clientId: params.clientId,
      staffId: params.staffId,
      weightKg: weightKg,
      measurementDate: measurementDate,
      permissionReference: permissionReference,
    );
  }

  /// Checks whether [staffId] has an active, valid permission to enter
  /// [clientId]'s weight.
  Future<bool> hasActivePermission(WeightEntryParams params) async {
    final permissions =
        await params.repository.getWeightEntryPermissions(params.clientId);
    return permissions.any(
      (p) => p.staffId == params.staffId && p.isValid,
    );
  }
}

final weightEntryControllerProvider = Provider<WeightEntryController>(
  (ref) => WeightEntryController(),
);
