import 'package:fitnep/model/authorization/profile_age.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/view/health_assessment/widgets/intake_form_fields.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

void main() {
  test('derives age from date of birth at the guardian threshold', () {
    final today = DateTime.utc(2026, 11, 26);

    expect(ageFromBirthDate('2008-11-27', today), 17);
    expect(ageFromBirthDate('2008-11-26', today), 18);
    expect(ageFromBirthDate('2010-02-29', today), isNull);
    expect(ageFromBirthDate('2027-01-01', today), isNull);
  });

  test('calculates BMI to one decimal from valid height and weight', () {
    expect(intakeBmi('175', '70'), 22.9);
    expect(intakeBmi('175', ''), isNull);
    expect(intakeBmi('301', '70'), isNull);
    expect(intakeBmi('175', '0'), isNull);
    expect(IntakeField.waist.measurement('72.5'), 72.5);
    expect(IntakeField.waist.measurement('501'), isNull);
  });

  test(
    'explains adult BMI categories and withholds them for children and teens',
    () {
      final underweight = assessBmi('164', '42', age: 30)!;
      expect(underweight.bmi, 15.6);
      expect(underweight.category, BmiCategory.underweight);
      expect(underweight.headline, 'Underweight');
      expect(underweight.explanation, isNotEmpty);

      expect(
        assessBmi('175', '70', age: 20)!.category,
        BmiCategory.normalWeight,
      );
      expect(assessBmi('170', '80', age: 30)!.category, BmiCategory.overweight);
      expect(assessBmi('170', '95', age: 30)!.category, BmiCategory.obesity);

      final minor = assessBmi('164', '42', age: 15)!;
      expect(minor.category, isNull);
      expect(minor.adultCategories, isFalse);
      expect(minor.explanation, contains('growth charts'));
      expect(assessBmi('164', '42', age: 19)!.category, isNull);
      expect(assessBmi('164', '42')!.category, isNull);

      expect(assessBmi('', '42'), isNull);
      expect(assessBmi('164', '0'), isNull);
    },
  );

  test('converts whole feet and fractional inches into centimeters', () {
    expect(heightInCentimeters('5', '7'), '170.18');
    expect(heightInCentimeters('5', '7.5'), '171.45');
    expect(heightInCentimeters('5', ''), '152.40');
    expect(heightInCentimeters('5', '12'), isNull);
    expect(heightInCentimeters('5.5', '7'), isNull);
    expect(heightInCentimeters('', '7'), isNull);
  });

  test('organizes the company intake questions into the four steps', () {
    expect(IntakeStep.values.map((step) => step.label), [
      'Personal details and measurements',
      'Goals, training and health',
      'Diabetes and lifestyle',
      'Food and dietary habits',
    ]);
    expect(IntakeStep.values.map((step) => step.fields.map((f) => f.key)), [
      [
        'full_name',
        'contact_phone',
        'contact_email',
        'gender',
        'current_country',
        'emergency_contact_phone',
        'package_choice',
        'height_cm',
        'weight_kg',
        'target_weight_kg',
      ],
      [
        'fitness_goals',
        'training_location',
        'gym_name',
        'training_experience',
        'workout_days',
        'session_duration',
        'workout_plan',
        'medical_history',
        'medications',
      ],
      [
        'diabetes',
        'daily_energy_levels',
        'daily_water_intake',
        'average_nightly_sleep_hours',
        'daily_activity_level',
        'workout_frequency',
        'diabetes_type',
        'diabetes_onset_year',
        'diabetes_hba1c',
        'diabetes_fbs',
        'diabetes_pbs',
        'diabetes_monitoring',
        'diabetes_insulin_use',
      ],
      [
        'dietary_preference',
        'food_preferences',
        'meal_types',
        'daily_cooking_time',
        'can_cook_daily',
        'meal_complexity',
        'repeat_meals',
        'cook_lunch_dinner_separately',
        'allergies',
        'dietary_restrictions',
        'disliked_foods',
        'two_day_food_intake_log',
      ],
    ]);
  });

  test('validates the new choice, phone, email and meal type fields', () {
    expect(
      validateIntakeField(IntakeField.gender, 'Male', complete: true),
      isNull,
    );
    expect(
      validateIntakeField(IntakeField.gender, 'Unknown', complete: true),
      isNotNull,
    );
    expect(
      validateIntakeField(IntakeField.contactPhone, '123', complete: true),
      isNotNull,
    );
    expect(
      validateIntakeField(IntakeField.contactEmail, 'nope', complete: true),
      isNotNull,
    );
    expect(
      validateIntakeField(
        IntakeField.mealTypes,
        'Breakfast, Dinner',
        complete: true,
      ),
      isNull,
    );
    expect(
      validateIntakeField(IntakeField.mealTypes, 'Snacks', complete: true),
      isNotNull,
    );
    expect(
      validateIntakeField(IntakeField.diabetes, 'Yes', complete: true),
      isNull,
    );
    expect(
      validateIntakeField(IntakeField.dailyWaterIntake, '2.5', complete: true),
      isNull,
    );
    expect(
      validateIntakeField(IntakeField.dailyWaterIntake, '101', complete: true),
      isNotNull,
    );
  });

  test('marks the required company form questions as required', () {
    const required = [
      IntakeField.fullName,
      IntakeField.contactPhone,
      IntakeField.contactEmail,
      IntakeField.gender,
      IntakeField.currentCountry,
      IntakeField.emergencyContactPhone,
      IntakeField.packageChoice,
      IntakeField.height,
      IntakeField.weight,
      IntakeField.medicalHistory,
      IntakeField.allergies,
      IntakeField.restrictions,
      IntakeField.foodPreferences,
      IntakeField.dietaryPreference,
      IntakeField.mealTypes,
      IntakeField.dailyCookingTime,
      IntakeField.canCookDaily,
      IntakeField.mealComplexity,
      IntakeField.repeatMeals,
      IntakeField.cookLunchDinner,
      IntakeField.dislikedFoods,
      IntakeField.twoDayFoodIntakeLog,
      IntakeField.dailyEnergyLevels,
      IntakeField.dailyWaterIntake,
      IntakeField.averageSleepHours,
      IntakeField.dailyActivityLevel,
      IntakeField.workoutFrequency,
    ];
    for (final field in required) {
      expect(field.required, isTrue, reason: field.key);
    }
    for (final field in [
      IntakeField.coupon,
      IntakeField.targetWeight,
      IntakeField.goals,
      IntakeField.medications,
      IntakeField.diabetes,
      IntakeField.diabetesType,
      IntakeField.diabetesOnsetYear,
      IntakeField.diabetesHbA1c,
      IntakeField.diabetesFbs,
      IntakeField.diabetesPbs,
      IntakeField.diabetesMonitoring,
      IntakeField.diabetesInsulinUse,
    ]) {
      expect(field.required, isFalse, reason: field.key);
    }
  });

  test('every required field is shown in an intake step', () {
    // Submission checks only the fields inside steps, so a required field
    // missing from every step could never be answered and the server would
    // reject the form.
    final controllers = <IntakeField, TextEditingController>{
      for (final field in IntakeField.values) field: TextEditingController(),
    };
    addTearDown(() {
      for (final controller in controllers.values) {
        controller.dispose();
      }
    });
    final visible = {
      for (final step in IntakeStep.values)
        ...visibleIntakeStepFields(step, controllers),
    };
    for (final field in IntakeField.values.where((field) => field.required)) {
      expect(
        IntakeStep.values.any((step) => step.fields.contains(field)),
        isTrue,
        reason: '${field.key} is in no step',
      );
      expect(visible, contains(field), reason: '${field.key} is hidden');
    }
    expect(
      IntakeStep.food.fields.indexOf(IntakeField.restrictions),
      IntakeStep.food.fields.indexOf(IntakeField.allergies) + 1,
    );
  });

  test('diabetes-specific questions are optional and only visible when diabetes is Yes', () {
    final controllers = <IntakeField, TextEditingController>{
      for (final field in IntakeField.values) field: TextEditingController(),
    };
    final diabetesSubFields = const [
      IntakeField.diabetesType,
      IntakeField.diabetesOnsetYear,
      IntakeField.diabetesHbA1c,
      IntakeField.diabetesFbs,
      IntakeField.diabetesPbs,
      IntakeField.diabetesMonitoring,
      IntakeField.diabetesInsulinUse,
    ];
    Iterable<IntakeField> visibleFields() =>
        visibleIntakeStepFields(IntakeStep.health, controllers);
    expect(visibleFields(), isNot(containsAll(diabetesSubFields)));
    controllers[IntakeField.diabetes]!.text = 'Yes';
    for (final field in diabetesSubFields) {
      expect(visibleFields(), contains(field), reason: field.key);
      expect(
        validateIntakeField(field, '', complete: true),
        isNull,
        reason: '${field.key} is optional',
      );
    }
    controllers[IntakeField.diabetes]!.text = 'No';
    expect(visibleFields(), isNot(containsAll(diabetesSubFields)));
  });
}
