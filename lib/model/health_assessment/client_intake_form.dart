import 'client_intake.dart';

import 'package:validators/validators.dart';

enum IntakeField {
  fullName('full_name', 'Full name', 160),
  contactPhone('contact_phone', 'Phone', 32),
  contactEmail('contact_email', 'Alternate email', 254),
  gender('gender', 'Gender', 16),
  currentCountry('current_country', 'Current country', 120),
  emergencyContactPhone(
    'emergency_contact_phone',
    'Emergency contact phone number',
    32,
  ),
  packageChoice('package_choice', 'Package you chose?', 120),
  coupon('coupon', 'Coupon', 160),
  height('height_cm', 'Height (cm)', 16, required: true, range: (30, 300)),
  weight('weight_kg', 'Weight (kg)', 16, required: true, range: (1, 500)),
  targetWeight('target_weight_kg', 'Target weight (kg)', 16, range: (1, 500)),
  waist('waist_cm', 'Waist (cm)', 16, range: (1, 500)),
  hip('hip_cm', 'Hips (cm)', 16, range: (1, 500)),
  chest('chest_cm', 'Chest (cm)', 16, range: (1, 500)),
  goals('fitness_goals', 'Main goal, specific concerns, or challenges', 1000),
  trainingLocation('training_location', 'Training location', 32),
  gymName('gym_name', 'Gym name', 120),
  trainingExperience('training_experience', 'Training experience', 32),
  workoutDays('workout_days', 'Workout days', 40),
  sessionDuration('session_duration', 'Time per workout', 32),
  workoutPlan('workout_plan', 'Workout plan notes', 1000),
  medicalHistory('medical_history', 'Medical history', 1000, required: true),
  medications('medications', 'Medications', 1000, required: true),
  diabetes('diabetes', 'Diabetes', 8, required: true),
  diabetesType('diabetes_type', 'Diabetes type', 32),
  diabetesOnsetYear('diabetes_onset_year', 'Year of diabetes onset', 4),
  diabetesHbA1c('diabetes_hba1c', 'HbA1c', 8, range: (0, 100)),
  diabetesFbs('diabetes_fbs', 'Fasting blood sugar (FBS)', 8, range: (0, 999)),
  diabetesPbs(
    'diabetes_pbs',
    'Post-meal blood sugar (PPBS)',
    8,
    range: (0, 999),
  ),
  diabetesMonitoring(
    'diabetes_monitoring',
    'Home blood sugar monitoring habits',
    1000,
  ),
  diabetesInsulinUse('diabetes_insulin_use', 'Insulin use', 8),
  dietaryPreference('dietary_preference', 'Food preference', 32),
  mealTypes('meal_types', 'Preferred meal types', 64),
  dailyCookingTime(
    'daily_cooking_time',
    'Daily time available for cooking (hours)',
    8,
    range: (0, 24),
  ),
  canCookDaily('can_cook_daily', 'Ability to cook daily', 8),
  mealComplexity(
    'meal_complexity',
    'Preference for simple or elaborate meals',
    16,
  ),
  repeatMeals('repeat_meals', 'Willingness to repeat meals', 8),
  cookLunchDinner(
    'cook_lunch_dinner_separately',
    'Ability to cook different meals for lunch and dinner',
    8,
  ),
  dislikedFoods('disliked_foods', 'Disliked or excluded foods', 1000),
  twoDayFoodIntakeLog(
    'two_day_food_intake_log',
    'Recent two-day food intake log',
    4000,
  ),
  dailyEnergyLevels('daily_energy_levels', 'Daily energy levels', 32),
  dailyWaterIntake(
    'daily_water_intake',
    'Daily water intake (liters)',
    8,
    range: (0, 100),
  ),
  averageSleepHours(
    'average_nightly_sleep_hours',
    'Average nightly sleep hours',
    8,
    range: (0, 24),
  ),
  dailyActivityLevel(
    'daily_activity_level',
    'Daily physical activity level',
    32,
  ),
  workoutFrequency('workout_frequency', 'Workout/exercise frequency', 16),
  allergies('allergies', 'Food allergies', 1000, required: true),
  restrictions(
    'dietary_restrictions',
    'Dietary restrictions',
    1000,
    required: true,
  ),
  foodPreferences('food_preferences', 'Most enjoyed foods', 1000);

  const IntakeField(
    this.key,
    this.label,
    this.maxLength, {
    this.required = false,
    this.range,
  });

  final String key;
  final String label;
  final int maxLength;
  final bool required;

  String get formLabel => required ? '$label *' : label;
  final (int, int)? range;

  double? measurement(String value) {
    if (range case (final min, final max)) {
      if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(value)) return null;
      final number = double.tryParse(value);
      if (number != null && number >= min && number <= max) return number;
    }
    return null;
  }
}

enum IntakeStep {
  measurements('Personal details and measurements', [
    IntakeField.fullName,
    IntakeField.contactPhone,
    IntakeField.contactEmail,
    IntakeField.gender,
    IntakeField.currentCountry,
    IntakeField.emergencyContactPhone,
    IntakeField.packageChoice,
    IntakeField.height,
    IntakeField.weight,
    IntakeField.targetWeight,
  ]),
  training('Goals, training and health', [
    IntakeField.goals,
    IntakeField.trainingLocation,
    IntakeField.gymName,
    IntakeField.trainingExperience,
    IntakeField.workoutDays,
    IntakeField.sessionDuration,
    IntakeField.workoutPlan,
    IntakeField.medicalHistory,
    IntakeField.medications,
  ]),
  health('Diabetes and lifestyle', [
    IntakeField.diabetes,
    IntakeField.dailyEnergyLevels,
    IntakeField.dailyWaterIntake,
    IntakeField.averageSleepHours,
    IntakeField.dailyActivityLevel,
    IntakeField.workoutFrequency,
    IntakeField.diabetesType,
    IntakeField.diabetesOnsetYear,
    IntakeField.diabetesHbA1c,
    IntakeField.diabetesFbs,
    IntakeField.diabetesPbs,
    IntakeField.diabetesMonitoring,
    IntakeField.diabetesInsulinUse,
  ]),
  food('Food and dietary habits', [
    IntakeField.dietaryPreference,
    IntakeField.foodPreferences,
    IntakeField.mealTypes,
    IntakeField.dailyCookingTime,
    IntakeField.canCookDaily,
    IntakeField.mealComplexity,
    IntakeField.repeatMeals,
    IntakeField.cookLunchDinner,
    IntakeField.allergies,
    IntakeField.restrictions,
    IntakeField.dislikedFoods,
    IntakeField.twoDayFoodIntakeLog,
  ]);

  const IntakeStep(this.label, this.fields);

  final String label;
  final List<IntakeField> fields;
}

class IntakeFormWorkspace {
  const IntakeFormWorkspace({
    required this.answers,
    required this.version,
    required this.draftRevision,
    required this.profileReady,
    this.paymentVerified = true,
    this.clientAge,
    this.latest,
  });

  final Map<IntakeField, String> answers;
  final int version;
  final int draftRevision;
  final bool? profileReady;
  final bool paymentVerified;
  final int? clientAge;
  final ClientIntake? latest;
}

typedef IntakeFormChange = ({
  Map<IntakeField, String> answers,
  int version,
  int draftRevision,
});

const centimetersPerInch = 2.54;
const inchesPerFoot = 12;

({String feet, String inches}) heightInFeetAndInches(String centimeters) {
  final height = IntakeField.height.measurement(centimeters);
  if (height == null) return (feet: '', inches: '');

  final hundredths = (height / centimetersPerInch * 100).round();
  const hundredthsPerFoot = inchesPerFoot * 100;
  return (
    feet: '${hundredths ~/ hundredthsPerFoot}',
    inches: (hundredths % hundredthsPerFoot / 100).toString(),
  );
}

String? heightInCentimeters(String feet, String inches) {
  if (!RegExp(r'^\d+$').hasMatch(feet) ||
      (inches.isNotEmpty && !RegExp(r'^\d+(?:\.\d+)?$').hasMatch(inches))) {
    return null;
  }
  final wholeFeet = int.tryParse(feet);
  final remainingInches = inches.isEmpty ? 0 : double.tryParse(inches);
  if (wholeFeet == null ||
      remainingInches == null ||
      remainingInches >= inchesPerFoot) {
    return null;
  }
  return ((wholeFeet * inchesPerFoot + remainingInches) * centimetersPerInch)
      .toStringAsFixed(2);
}

String? validateHeightInFeetAndInches(
  String centimeters,
  String feet,
  String inches, {
  required bool complete,
}) {
  if (centimeters.isEmpty) {
    if (feet.isNotEmpty || inches.isNotEmpty) {
      return 'Use whole feet and inches under 12.';
    }
    return complete ? 'Height is required.' : null;
  }
  if (IntakeField.height.measurement(centimeters) == null) {
    final (min, max) = IntakeField.height.range!;
    return 'Height must be $min–$max cm.';
  }
  return null;
}

double? intakeBmi(String height, String weight) {
  final cm = IntakeField.height.measurement(height);
  final kg = IntakeField.weight.measurement(weight);
  if (cm == null || kg == null) return null;
  final metres = cm / 100;
  return (10 * (kg / (metres * metres))).round() / 10;
}

enum BmiCategory { underweight, normalWeight, overweight, obesity }

/// A read-only screening interpretation. It is deliberately not a diagnosis.
class BmiAssessment {
  const BmiAssessment({
    required this.bmi,
    required this.category,
    required this.headline,
    required this.explanation,
    required this.adultCategories,
  });

  final double bmi;

  /// Null when adult categories would be misleading (children and teens).
  final BmiCategory? category;
  final String headline;
  final String explanation;
  final bool adultCategories;

  String get valueLabel => '${bmi.toStringAsFixed(1)} kg/m²';
}

BmiAssessment? assessBmi(String height, String weight, {int? age}) {
  final bmi = intakeBmi(height, weight);
  if (bmi == null) return null;
  return bmiAssessmentFor(bmi, age: age);
}

BmiAssessment bmiAssessmentFor(double bmi, {int? age}) {
  if (age == null || age < 20) {
    return BmiAssessment(
      bmi: bmi,
      category: null,
      headline: age == null
          ? 'Age needed for BMI category'
          : 'Age-specific assessment needed',
      explanation: age == null
          ? 'Add your date of birth to see the interpretation for your age.'
          : 'Your dietitian can interpret this value using growth charts for your age and sex.',
      adultCategories: false,
    );
  }
  final (category, headline, explanation) = switch (bmi) {
    < 18.5 => (
      BmiCategory.underweight,
      'Underweight',
      'This is below the typical adult BMI range. Your dietitian can review '
          'nutrition, recent illness and other factors.',
    ),
    < 25 => (
      BmiCategory.normalWeight,
      'Normal weight',
      'This is within the typical adult BMI range. Keep focusing on balanced '
          'meals and regular activity.',
    ),
    < 30 => (
      BmiCategory.overweight,
      'Overweight',
      'This is above the typical adult BMI range. Your dietitian can help with '
          'realistic nutrition and activity goals.',
    ),
    _ => (
      BmiCategory.obesity,
      'Obesity',
      'This is well above the typical adult BMI range. A dietitian can review '
          'it together with your health history and goals.',
    ),
  };
  return BmiAssessment(
    bmi: bmi,
    category: category,
    headline: headline,
    explanation: explanation,
    adultCategories: true,
  );
}

bool _isPhoneNumber(String value) {
  if (value.isEmpty) return false;
  final digitsOnly = value.replaceAll(RegExp(r'\D'), '');
  return digitsOnly.length >= 7 && digitsOnly.length <= 15;
}

bool _isEmail(String value) => isEmail(value);

bool _isChoice(IntakeField field, String value) {
  final choices = switch (field) {
    IntakeField.gender => const ['Male', 'Female', 'Other'],
    IntakeField.diabetes => const ['Yes', 'No'],
    IntakeField.diabetesType => const [
      'Type 1',
      'Type 2',
      'Gestational',
      'Other',
    ],
    IntakeField.dietaryPreference => const ['Vegetarian', 'Non-vegetarian'],
    IntakeField.dailyEnergyLevels => const ['Low', 'Medium', 'High'],
    IntakeField.dailyActivityLevel => const ['Low', 'Medium', 'High'],
    IntakeField.canCookDaily => const ['Yes', 'No'],
    IntakeField.mealComplexity => const ['Simple', 'Elaborate'],
    IntakeField.repeatMeals => const ['Yes', 'No'],
    IntakeField.cookLunchDinner => const ['Yes', 'No'],
    IntakeField.diabetesInsulinUse => const ['Yes', 'No'],
    _ => null,
  };
  return choices?.contains(value) ?? false;
}

bool _isMealType(String value) {
  switch (value) {
    case 'Breakfast':
    case 'Lunch':
    case 'Snack':
    case 'Dinner':
      return true;
    default:
      return false;
  }
}

String? validateIntakeField(
  IntakeField field,
  String value, {
  required bool complete,
}) {
  if (value.isEmpty) {
    return complete && field.required ? '${field.label} is required.' : null;
  }
  if (field.range case (final min, final max)) {
    if (field.measurement(value) == null) {
      return 'Enter a value from $min to $max.';
    }
  }
  if (_isChoiceField(field) && !_isChoice(field, value)) {
    return '${field.label} has an invalid value.';
  }
  if ((field == IntakeField.contactPhone ||
          field == IntakeField.emergencyContactPhone) &&
      !_isPhoneNumber(value)) {
    return 'Enter a phone number with 7 to 15 digits.';
  }
  if (field == IntakeField.contactEmail && !_isEmail(value)) {
    return 'Enter a valid alternate email address.';
  }
  if (field == IntakeField.mealTypes) {
    final parts = value
        .split(',')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList();
    if (parts.isEmpty || !parts.every(_isMealType)) {
      return 'Choose at least one meal type.';
    }
  }
  return null;
}

bool _isChoiceField(IntakeField field) {
  return switch (field) {
    IntakeField.gender ||
    IntakeField.diabetes ||
    IntakeField.diabetesType ||
    IntakeField.dietaryPreference ||
    IntakeField.dailyEnergyLevels ||
    IntakeField.dailyActivityLevel ||
    IntakeField.canCookDaily ||
    IntakeField.mealComplexity ||
    IntakeField.repeatMeals ||
    IntakeField.cookLunchDinner ||
    IntakeField.diabetesInsulinUse => true,
    _ => false,
  };
}
