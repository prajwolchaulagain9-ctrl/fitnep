import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/step_goal.dart';
import '../authorization/authorization_repository.dart';

final stepGoalRepositoryProvider = Provider<StepGoalRepository>(
  (ref) => StepGoalRepository(ref.watch(authorizationRepositoryProvider)),
);

/// The signed-in client's daily step goal. The server checks that it is
/// theirs and decides the Nepal date it starts.
class StepGoalRepository {
  const StepGoalRepository(this._api);

  final AuthorizationRepository _api;

  String _path(String clientId) =>
      'clients/${Uri.encodeComponent(clientId)}/step-goal';

  Future<StepGoal> load(String clientId) async =>
      StepGoal.fromJson(await _api.request(_path(clientId)));

  /// Sending the same goal again is safe.
  Future<StepGoal> save(
    String clientId, {
    required int goalSteps,
    required int revision,
  }) async => StepGoal.fromJson(
    await _api.request(
      _path(clientId),
      method: 'PUT',
      data: {'goal_steps': goalSteps, 'revision': revision},
    ),
  );
}
