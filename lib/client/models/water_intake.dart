import '../../shared/nepal_time.dart';

/// The most one entry may hold; the server refuses more.
const maxWaterEntryMl = 10000;

/// The daily targets a dietitian may set, as on the server.
const minWaterTargetMl = 500;
const maxWaterTargetMl = 6000;

/// One saved amount. The server decides its day and time.
class WaterIntakeEntry {
  const WaterIntakeEntry({
    required this.id,
    required this.amountMl,
    required this.recordedAt,
  });

  factory WaterIntakeEntry.fromJson(Map<String, dynamic> json) =>
      WaterIntakeEntry(
        id: json['id'] as String,
        amountMl: json['amount_ml'] as int,
        recordedAt: DateTime.parse(json['recorded_at'] as String).toUtc(),
      );

  final String id;
  final int amountMl;
  final DateTime recordedAt;

  /// The Nepal wall-clock time, whatever the phone's time zone.
  DateTime get nepalTime => nepalWallClock(recordedAt);
}

/// One day of the weekly chart. [targetMl] is null when nothing was saved
/// that day, so no goal is known for it.
class WaterIntakeWeekDay {
  const WaterIntakeWeekDay({
    required this.date,
    required this.totalMl,
    required this.targetMl,
  });

  factory WaterIntakeWeekDay.fromJson(Map<String, dynamic> json) =>
      WaterIntakeWeekDay(
        date: json['date'] as String,
        totalMl: json['total_ml'] as int,
        targetMl: json['target_ml'] as int?,
      );

  final String date;
  final int totalMl;
  final int? targetMl;

  DateTime get day => DateTime.parse('${date}T00:00:00Z');
}

/// Today's water as the server knows it, with what the tracker compares it to.
class WaterIntakeToday {
  const WaterIntakeToday({
    required this.date,
    required this.totalMl,
    required this.targetMl,
    required this.hasDietitianTarget,
    required this.latestEntryId,
    required this.entries,
    required this.nextTargetMl,
    required this.yesterdayByNowMl,
    required this.week,
  });

  factory WaterIntakeToday.fromJson(Map<String, dynamic> json) {
    List<T> list<T>(Object? value, T Function(Map<String, dynamic>) read) => [
      for (final item in value as List)
        read(Map<String, dynamic>.from(item as Map)),
    ];
    final target = json['target_ml'] as int;
    if (target <= 0) throw const FormatException('Invalid water target.');
    return WaterIntakeToday(
      date: json['date'] as String,
      totalMl: json['total_ml'] as int,
      targetMl: target,
      hasDietitianTarget: json['target_source'] == 'dietitian',
      latestEntryId: json['latest_entry_id'] as String?,
      entries: list(json['entries'], WaterIntakeEntry.fromJson),
      nextTargetMl: (json['next_target'] as Map?)?['target_ml'] as int?,
      yesterdayByNowMl: (json['yesterday'] as Map)['total_by_now_ml'] as int,
      week: list(json['week'], WaterIntakeWeekDay.fromJson),
    );
  }

  /// The Nepal date the server answered for.
  final String date;
  final int totalMl;
  final int targetMl;

  /// False while the labelled 2 L default applies.
  final bool hasDietitianTarget;

  /// The only entry that can be undone.
  final String? latestEntryId;
  final List<WaterIntakeEntry> entries;

  /// A new target that starts tomorrow.
  final int? nextTargetMl;

  /// Yesterday's water up to the same Nepal time as now.
  final int yesterdayByNowMl;

  /// Seven days, oldest first, today last.
  final List<WaterIntakeWeekDay> week;

  /// This day after a saved change, from the server's own totals.
  WaterIntakeToday saved(
    WaterIntakeChange change,
    List<WaterIntakeEntry> entries,
  ) => WaterIntakeToday(
    date: date,
    totalMl: change.totalMl,
    targetMl: change.targetMl,
    hasDietitianTarget: change.hasDietitianTarget,
    latestEntryId: change.latestEntryId,
    entries: entries,
    nextTargetMl: nextTargetMl,
    yesterdayByNowMl: yesterdayByNowMl,
    week: [
      for (final day in week)
        day.date == date
            ? WaterIntakeWeekDay(
                date: date,
                totalMl: change.totalMl,
                targetMl: change.targetMl,
              )
            : day,
    ],
  );
}

/// The server's answer to adding or undoing water.
class WaterIntakeChange {
  const WaterIntakeChange({
    required this.date,
    required this.totalMl,
    required this.targetMl,
    required this.hasDietitianTarget,
    required this.latestEntryId,
    this.entry,
  });

  factory WaterIntakeChange.fromJson(Map<String, dynamic> json) =>
      WaterIntakeChange(
        date: json['date'] as String,
        totalMl: json['total_ml'] as int,
        targetMl: json['target_ml'] as int,
        hasDietitianTarget: json['target_source'] == 'dietitian',
        latestEntryId: json['latest_entry_id'] as String?,
        entry: json['entry'] == null
            ? null
            : WaterIntakeEntry.fromJson(
                Map<String, dynamic>.from(json['entry'] as Map),
              ),
      );

  final String date;
  final int totalMl;
  final int targetMl;
  final bool hasDietitianTarget;
  final String? latestEntryId;
  final WaterIntakeEntry? entry;
}

/// A client's daily water target as their dietitian sees it.
class WaterTargetSettings {
  const WaterTargetSettings({
    required this.revision,
    required this.currentMl,
    required this.isDefault,
    required this.nextMl,
  });

  factory WaterTargetSettings.fromJson(Map<String, dynamic> json) {
    final current = json['current'] as Map;
    return WaterTargetSettings(
      revision: json['revision'] as int,
      currentMl: current['target_ml'] as int,
      isDefault: current['source'] != 'dietitian',
      nextMl: (json['next'] as Map?)?['target_ml'] as int?,
    );
  }

  /// Sent back with a change, so a newer one is never overwritten.
  final int revision;
  final int currentMl;
  final bool isDefault;

  /// A saved target that starts tomorrow.
  final int? nextMl;
}
