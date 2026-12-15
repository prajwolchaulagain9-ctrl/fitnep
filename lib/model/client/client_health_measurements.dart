import '../health_assessment/client_intake_form.dart';
import '../onboarding/client_onboarding_status.dart';

/// The latest available measurements for the client's current BMI.
class ClientHealthSnapshot {
  const ClientHealthSnapshot({this.heightCm, this.weightKg, this.age});

  factory ClientHealthSnapshot.fromSaved({
    required List<WeightEntry> history,
    ClientOnboardingProgress? setup,
    int? age,
  }) {
    final latestHeight = history.reversed
        .where((entry) => entry.heightCm != null)
        .firstOrNull
        ?.heightCm;
    return ClientHealthSnapshot(
      heightCm:
          latestHeight ?? _measurement(IntakeField.height, setup?.heightCm),
      weightKg:
          history.lastOrNull?.weightKg ??
          _measurement(IntakeField.weight, setup?.weightKg),
      age: age,
    );
  }

  final double? heightCm;
  final double? weightKg;
  final int? age;

  BmiAssessment? get bmi => assessBmi(
    heightCm?.toString() ?? '',
    weightKg?.toString() ?? '',
    age: age,
  );
}

/// One weight and its optional height, recorded in a submitted intake version.
class WeightEntry {
  const WeightEntry({
    required this.weightKg,
    required this.recordedAt,
    this.heightCm,
  });

  static WeightEntry? fromJson(Map<String, dynamic> json) {
    final details = json['details'];
    final date = json['recorded_at'];
    if (details is! Map || date is! String) return null;
    final weight = _measurement(IntakeField.weight, details['weight_kg']);
    final recordedAt = DateTime.tryParse(date);
    if (weight == null || recordedAt == null) return null;
    return WeightEntry(
      weightKg: weight,
      heightCm: _measurement(IntakeField.height, details['height_cm']),
      recordedAt: recordedAt.toUtc(),
    );
  }

  final double weightKg;
  final double? heightCm;
  final DateTime recordedAt;
}

double? _measurement(IntakeField field, Object? value) =>
    value is num ? field.measurement(value.toString()) : null;
