/// The habit badges, in display order. The server decides what is earned.
enum AchievementBadge {
  hydrationHero(
    'hydration_hero',
    'Hydration Hero',
    'Reach the daily water target your dietitian set for you.',
  ),
  mealChampion(
    'meal_champion',
    'Meal Champion',
    'Record every planned meal in one day. Meals you changed or skipped count '
        'too: this badge is for keeping track, not for eating perfectly.',
  ),
  consistencyStar(
    'consistency_star',
    'Consistency Star',
    'Track your meals and water 7 days in a row.',
  ),
  comebackChampion(
    'comeback_champion',
    'Comeback Champion',
    'Start tracking again after 3 or more missed days.',
  ),
  workoutWarrior(
    'workout_warrior',
    'Workout Warrior',
    'FitNep does not track workouts yet, so this badge cannot be earned yet.',
  );

  const AchievementBadge(this.id, this.title, this.rule);
  final String id;
  final String title;

  /// How it is earned, in plain words.
  final String rule;
}

typedef BadgeProgress = ({
  AchievementBadge badge,
  bool available,
  bool earned,

  /// The Nepal date it was earned, `YYYY-MM-DD`.
  String? earnedOn,
});

typedef StreakDay = ({String date, bool today, bool tracked});

/// Today's goals, the streak and the badges from
/// `GET /clients/:id/engagement`. Every figure and percentage is the server's.
class ClientEngagement {
  const ClientEngagement({
    required this.today,
    required this.hasMeals,
    required this.plannedMeals,
    required this.recordedMeals,
    required this.waterMl,
    required this.waterTargetMl,
    required this.hasDietitianTarget,
    required this.overallPercent,
    required this.streakDays,
    required this.week,
    required this.badges,
    this.outdated = false,
  });

  factory ClientEngagement.fromJson(Map<String, dynamic> json) {
    int count(Map<dynamic, dynamic> source, String key) =>
        switch (source[key]) {
          final int value when value >= 0 => value,
          _ => throw FormatException('Invalid engagement figure: $key.'),
        };
    if (json case {
      'today': final String today,
      'goals': {
        'meals': final Map<dynamic, dynamic> meals,
        'water': final Map<dynamic, dynamic> water,
      },
      'streak': {'days': final List<dynamic> days},
      'badges': final List<dynamic> badges,
    }) {
      final percent = count(json['goals'] as Map, 'overall_percent');
      if (percent > 100 || days.length != 7) {
        throw const FormatException('Invalid engagement summary.');
      }
      final byId = {for (final badge in badges) (badge as Map)['id']: badge};
      return ClientEngagement(
        today: today,
        hasMeals: meals['active'] == true,
        plannedMeals: count(meals, 'planned'),
        recordedMeals: count(meals, 'recorded'),
        waterMl: count(water, 'total_ml'),
        waterTargetMl: count(water, 'target_ml'),
        hasDietitianTarget: water['target_source'] == 'dietitian',
        overallPercent: percent,
        streakDays: count(json['streak'] as Map, 'current_days'),
        week: [
          for (final day in days)
            (
              date: (day as Map)['date'] as String,
              today: day['today'] == true,
              tracked: day['tracked'] == true,
            ),
        ],
        badges: [
          for (final badge in AchievementBadge.values)
            (
              badge: badge,
              available: byId[badge.id]?['available'] == true,
              earned: byId[badge.id]?['earned'] == true,
              earnedOn: byId[badge.id]?['earned_on'] as String?,
            ),
        ],
      );
    }
    throw const FormatException('Invalid engagement summary.');
  }

  /// The same figures after a later read failed.
  ClientEngagement asOutdated() => ClientEngagement(
    today: today,
    hasMeals: hasMeals,
    plannedMeals: plannedMeals,
    recordedMeals: recordedMeals,
    waterMl: waterMl,
    waterTargetMl: waterTargetMl,
    hasDietitianTarget: hasDietitianTarget,
    overallPercent: overallPercent,
    streakDays: streakDays,
    week: week,
    badges: badges,
    outdated: true,
  );

  /// The server's Nepal date, `YYYY-MM-DD`, these figures are for.
  final String today;

  /// The last read failed, so these are the last known figures.
  final bool outdated;

  /// False on a day without planned meals; they then count for nothing.
  final bool hasMeals;
  final int plannedMeals;
  final int recordedMeals;
  final int waterMl;
  final int waterTargetMl;
  final bool hasDietitianTarget;
  final int overallPercent;
  final int streakDays;

  /// Seven days, oldest first, today last.
  final List<StreakDay> week;
  final List<BadgeProgress> badges;
}
