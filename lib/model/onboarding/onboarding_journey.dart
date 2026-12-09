import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repo/authorization/authorization_repository.dart';

enum OnboardingStepState { notStarted, inProgress, completed, locked }

extension OnboardingStepStateLabel on OnboardingStepState {
  String get label => switch (this) {
    OnboardingStepState.notStarted => 'Not started',
    OnboardingStepState.inProgress => 'In progress',
    OnboardingStepState.completed => 'Completed',
    OnboardingStepState.locked => 'Locked',
  };
}

class ClientOnboardingStep {
  const ClientOnboardingStep({
    required this.key,
    required this.label,
    required this.state,
    this.redacted = false,
  });

  factory ClientOnboardingStep.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Invalid onboarding step.');
    final state = switch (json['state']) {
      'not_started' => OnboardingStepState.notStarted,
      'in_progress' => OnboardingStepState.inProgress,
      'completed' => OnboardingStepState.completed,
      'locked' => OnboardingStepState.locked,
      _ => throw const FormatException('Unknown onboarding step state.'),
    };
    if (json['key'] is! String || json['label'] is! String) {
      throw const FormatException('Invalid onboarding step.');
    }
    return ClientOnboardingStep(
      key: json['key'] as String,
      label: json['label'] as String,
      state: state,
      redacted: json['redacted'] == true,
    );
  }

  final String key;
  final String label;
  final OnboardingStepState state;
  final bool redacted;
}

class ClientOnboardingJourney {
  const ClientOnboardingJourney({
    required this.steps,
    required this.currentStepKey,
    required this.completedCount,
    required this.total,
  });

  factory ClientOnboardingJourney.fromJson(Object? json) {
    if (json is! Map || json['steps'] is! List) {
      throw const FormatException('Invalid onboarding progress.');
    }
    final steps = (json['steps'] as List)
        .map(ClientOnboardingStep.fromJson)
        .toList(growable: false);
    final current = json['current_step'];
    final completed = json['completed_count'];
    if (steps.isEmpty ||
        current is! String ||
        completed is! int ||
        completed < 0 ||
        completed > steps.length) {
      throw const FormatException('Invalid onboarding progress.');
    }
    return ClientOnboardingJourney(
      steps: steps,
      currentStepKey: current,
      completedCount: completed,
      total: steps.length,
    );
  }

  final List<ClientOnboardingStep> steps;
  final String currentStepKey;
  final int completedCount;
  final int total;

  bool get isComplete => completedCount == total;

  ClientOnboardingStep? get currentStep {
    for (final step in steps) {
      if (step.key == currentStepKey) return step;
    }
    return null;
  }
}

class OnboardingProgressSummary {
  const OnboardingProgressSummary({
    required this.currentStepKey,
    required this.currentStepLabel,
    required this.completedCount,
    required this.total,
  });

  factory OnboardingProgressSummary.fromJson(Object? json) {
    if (json is! Map ||
        json['current_step'] is! String ||
        json['current_step_label'] is! String ||
        json['completed_count'] is! int ||
        json['total'] is! int) {
      throw const FormatException('Invalid onboarding summary.');
    }
    return OnboardingProgressSummary(
      currentStepKey: json['current_step'] as String,
      currentStepLabel: json['current_step_label'] as String,
      completedCount: json['completed_count'] as int,
      total: json['total'] as int,
    );
  }

  final String currentStepKey;
  final String currentStepLabel;
  final int completedCount;
  final int total;

  String get label => completedCount >= total
      ? 'Complete'
      : '$completedCount of $total · $currentStepLabel';
}

final clientOnboardingJourneyProvider = FutureProvider.autoDispose
    .family<ClientOnboardingJourney, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('onboarding/me');
      return ClientOnboardingJourney.fromJson(response['onboarding']);
    }, retry: (_, _) => null);

final assignedOnboardingJourneyProvider = FutureProvider.autoDispose
    .family<ClientOnboardingJourney, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('clients/${Uri.encodeComponent(clientId)}/onboarding');
      return ClientOnboardingJourney.fromJson(response['onboarding']);
    }, retry: (_, _) => null);
