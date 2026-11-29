enum ClientOnboardingStatus { pending, skipped, completed }

class ClientOnboardingProgress {
  const ClientOnboardingProgress({
    required this.status,
    this.heightCm,
    this.weightKg,
  });

  factory ClientOnboardingProgress.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('Missing onboarding progress.');
    }
    final status = switch (json['status']) {
      'required' || 'draft' => ClientOnboardingStatus.pending,
      'skipped' => ClientOnboardingStatus.skipped,
      'completed' => ClientOnboardingStatus.completed,
      _ => throw const FormatException('Unknown onboarding status.'),
    };
    return ClientOnboardingProgress(
      status: status,
      heightCm: json['heightCm'] as num?,
      weightKg: json['weightKg'] as num?,
    );
  }

  final ClientOnboardingStatus status;
  final num? heightCm;
  final num? weightKg;
}
