import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/step_goal.dart';
import '../../repo/client/step_goal_repository.dart';

/// The daily step goal of one client.
final stepGoalProvider = FutureProvider.autoDispose.family<StepGoal, String>(
  (ref, clientId) => ref.watch(stepGoalRepositoryProvider).load(clientId),
  retry: (_, _) => null,
);
