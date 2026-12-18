import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/weight_update_request.dart';
import '../../repo/authorization/authorization_repository.dart';

/// Parameters for staff weight update request operations.
class WeightRequestParams {
  const WeightRequestParams({
    required this.clientId,
    required this.repository,
    required this.staffId,
    this.message,
    this.requestId,
  });

  final String clientId;
  final AuthorizationRepository repository;
  final String staffId;
  final String? message;
  final String? requestId;
}

/// Controller for staff requesting a client to record a weight update.
///
/// Provides functions to create a weight update request and mark it complete.
/// Follows the Provider-returning-function pattern used by
/// [weightRecordControllerProvider].
class WeightRequestController {
  WeightRequestController();

  /// Requests that [clientId] record a weight update.
  ///
  /// Creates a [WeightUpdateRequest] via the backend API. Returns the created
  /// request.
  Future<WeightUpdateRequest> requestUpdate(WeightRequestParams params) async {
    final request = await params.repository.requestWeightUpdate(
      clientId: params.clientId,
      staffId: params.staffId,
      message: params.message,
    );
    return request;
  }

  /// Marks a weight update request as completed after the client records
  /// their weight in response.
  Future<void> completeRequest(WeightRequestParams params) async {
    await params.repository.completeWeightUpdateRequest(
      params.clientId,
      params.requestId!,
    );
  }
}

final weightRequestControllerProvider = Provider<WeightRequestController>(
  (ref) => WeightRequestController(),
);
