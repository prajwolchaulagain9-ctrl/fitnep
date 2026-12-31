import '../../health_assessment/models/client_intake_form.dart';
import '../../onboarding/client_onboarding_status.dart';

/// The latest available measurements for the client's current BMI.
class ClientHealthSnapshot {
  const ClientHealthSnapshot({
    this.heightCm,
    this.weightKg,
    this.age,
    this.weightPending = false,
    this.mayBeOutdated = false,
  });

  /// [latestWeightKg] is the newest weight from every source. Without it the
  /// newest submitted weight is used, then the one from setup.
  factory ClientHealthSnapshot.fromSaved({
    required List<MeasurementEntry> history,
    ClientOnboardingProgress? setup,
    int? age,
    double? latestWeightKg,
    bool weightPending = false,
    bool mayBeOutdated = false,
  }) {
    final latestHeight = history.reversed
        .where((entry) => entry.heightCm != null)
        .firstOrNull
        ?.heightCm;
    final latestWeight = history.reversed
        .where((entry) => entry.weightKg != null)
        .firstOrNull
        ?.weightKg;
    return ClientHealthSnapshot(
      heightCm:
          latestHeight ?? _measurement(IntakeField.height, setup?.heightCm),
      weightKg:
          latestWeightKg ??
          latestWeight ??
          _measurement(IntakeField.weight, setup?.weightKg),
      age: age,
      weightPending: weightPending,
      mayBeOutdated: mayBeOutdated,
    );
  }

  final double? heightCm;
  final double? weightKg;
  final int? age;

  /// The weight is saved on this phone and not on the server yet.
  final bool weightPending;

  /// A source could not be read, so a newer or missing value may exist.
  final bool mayBeOutdated;

  BmiAssessment? get bmi => assessBmi(
    heightCm?.toString() ?? '',
    weightKg?.toString() ?? '',
    age: age,
  );
}

/// Measurements taken together during an intake or BMI check-in.
class MeasurementEntry {
  const MeasurementEntry({
    required this.recordedAt,
    this.weightKg,
    this.heightCm,
  });

  static MeasurementEntry? fromJson(Map<String, dynamic> json) {
    final details = json['details'];
    final date = json['recorded_at'];
    if (details is! Map || date is! String) return null;
    final weight = _measurement(IntakeField.weight, details['weight_kg']);
    final height = _measurement(IntakeField.height, details['height_cm']);
    final recordedAt = DateTime.tryParse(date);
    if ((weight == null && height == null) || recordedAt == null) return null;
    return MeasurementEntry(
      weightKg: weight,
      heightCm: height,
      recordedAt: recordedAt.toUtc(),
    );
  }

  final double? weightKg;
  final double? heightCm;
  final DateTime recordedAt;
}

/// A submitted measurement that can be plotted in the existing weight chart.
class WeightEntry {
  const WeightEntry({
    required this.weightKg,
    required this.recordedAt,
    this.heightCm,
  });

  final double weightKg;
  final double? heightCm;
  final DateTime recordedAt;
}

double? _measurement(IntakeField field, Object? value) =>
    value is num ? field.measurement(value.toString()) : null;
