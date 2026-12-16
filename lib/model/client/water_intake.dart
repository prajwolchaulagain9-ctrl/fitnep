/// A single water intake entry logged by the client for a specific day.
class WaterIntakeEntry {
  const WaterIntakeEntry({
    required this.id,
    required this.clientId,
    required this.date,
    required this.amountMl,
    required this.recordedAt,
  });

  factory WaterIntakeEntry.fromJson(Map<String, dynamic> json) {
    return WaterIntakeEntry(
      id: json['id'] as String,
      clientId: json['client_id'] as String,
      date: json['date'] as String,
      amountMl: json['amount_ml'] as int,
      recordedAt: DateTime.parse(json['recorded_at'] as String).toUtc(),
    );
  }

  final String id;
  final String clientId;
  final String date;
  final int amountMl;
  final DateTime recordedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'client_id': clientId,
    'date': date,
    'amount_ml': amountMl,
    'recorded_at': recordedAt.toIso8601String(),
  };
}

/// The result of reading water intake for a single day.
class WaterIntakeDay {
  const WaterIntakeDay({
    required this.date,
    required this.entries,
    required this.totalMl,
    required this.targetMl,
  });

  factory WaterIntakeDay.fromJson(Map<String, dynamic> json) {
    return WaterIntakeDay(
      date: json['date'] as String,
      entries: (json['entries'] as List? ?? const [])
          .map((e) => WaterIntakeEntry.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      totalMl: json['total_ml'] as int,
      targetMl: json['target_ml'] as int,
    );
  }

  final String date;
  final List<WaterIntakeEntry> entries;
  final int totalMl;
  final int targetMl;

  double get progress => targetMl == 0 ? 0 : totalMl / targetMl;

  int get remaining => (targetMl - totalMl).clamp(0, targetMl);
}

/// The result of reading water intake history across multiple days.
class WaterIntakeHistoryDay {
  const WaterIntakeHistoryDay({
    required this.date,
    required this.totalMl,
  });

  factory WaterIntakeHistoryDay.fromJson(Map<String, dynamic> json) {
    return WaterIntakeHistoryDay(
      date: json['date'] as String,
      totalMl: json['total_ml'] as int,
    );
  }

  final String date;
  final int totalMl;
}

const defaultDailyWaterTargetMl = 2000;
const maxWaterEntryMl = 10000;
