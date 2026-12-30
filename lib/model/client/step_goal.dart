/// The daily goals a client may set, as on the server.
const minStepGoal = 500;
const maxStepGoal = 50000;

/// The client's own daily step goal, as the server knows it.
class StepGoal {
  const StepGoal({
    required this.today,
    required this.goalSteps,
    required this.revision,
  });

  factory StepGoal.fromJson(Map<String, dynamic> json) {
    final goal = json['goal_steps'] as int?;
    if (goal != null && (goal < minStepGoal || goal > maxStepGoal)) {
      throw const FormatException('Invalid step goal.');
    }
    return StepGoal(
      today: json['today'] as String,
      goalSteps: goal,
      revision: json['revision'] as int,
    );
  }

  /// The server's Nepal date (YYYY-MM-DD).
  final String today;

  /// Null until the client sets a goal: there is no default.
  final int? goalSteps;

  /// Sent back with a change, so that an older one never overwrites it.
  final int revision;
}

/// Steps that were really recorded, compared with a goal. Without step data
/// there is no progress to show, so never create one with zero steps instead.
class StepGoalProgress {
  const StepGoalProgress({required this.steps, required this.goalSteps});

  final int steps;
  final int goalSteps;

  bool get reached => steps >= goalSteps;
  int get remaining => reached ? 0 : goalSteps - steps;
  int get extra => reached ? steps - goalSteps : 0;

  /// Whole percent, at most 100. Rounded down, so it never says 100% early.
  int get percent => reached ? 100 : steps * 100 ~/ goalSteps;
}
