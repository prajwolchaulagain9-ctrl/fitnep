export const intakeFields = {
  full_name: { label: "Full name", max: 160 },
  age: { label: "Age", max: 3 },
  date_of_birth: { label: "Date of birth", max: 10 },
  contact_email: { label: "Email", max: 254 },
  contact_phone: { label: "Phone", max: 32 },
  height_cm: { label: "Height", max: 16, minValue: 30, maxValue: 300 },
  weight_kg: { label: "Weight", max: 16, minValue: 1, maxValue: 500 },
  target_weight_kg: { label: "Target weight (kg)", max: 16, minValue: 1, maxValue: 500 },
  gender: { label: "Gender", max: 16 },
  current_country: { label: "Current country", max: 120 },
  emergency_contact_phone: { label: "Emergency contact phone number", max: 32 },
  package_choice: { label: "Package you chose?", max: 120 },
  coupon: { label: "Coupon", max: 160 },
  fitness_goals: { label: "Main goal, specific concerns, or challenges", max: 1000 },
  training_location: { label: "Training location", max: 32 },
  gym_name: { label: "Gym name", max: 120 },
  training_experience: { label: "Training experience", max: 32 },
  workout_days: { label: "Workout days", max: 40 },
  session_duration: { label: "Time per workout", max: 32 },
  workout_plan: { label: "Workout plan notes", max: 1000 },
  medical_history: { label: "Medical conditions and health problems", max: 1000 },
  medications: { label: "Current medications, supplements, and dosages", max: 1000 },
  diabetes: { label: "Diabetes", max: 8 },
  diabetes_type: { label: "Diabetes type", max: 32 },
  diabetes_onset_year: { label: "Year of diabetes onset", max: 4 },
  diabetes_hba1c: { label: "HbA1c", max: 8, minValue: 0, maxValue: 100 },
  diabetes_fbs: { label: "Fasting blood sugar (FBS)", max: 8, minValue: 0, maxValue: 999 },
  diabetes_pbs: { label: "Post-meal blood sugar (PPBS)", max: 8, minValue: 0, maxValue: 999 },
  diabetes_monitoring: { label: "Home blood sugar monitoring habits", max: 1000 },
  diabetes_insulin_use: { label: "Insulin use", max: 8 },
  dietary_preference: { label: "Food preference", max: 32 },
  meal_types: { label: "Preferred meal types", max: 64 },
  daily_cooking_time: { label: "Daily time available for cooking (hours)", max: 8, minValue: 0, maxValue: 24 },
  can_cook_daily: { label: "Ability to cook daily", max: 8 },
  meal_complexity: { label: "Preference for simple or elaborate meals", max: 16 },
  repeat_meals: { label: "Willingness to repeat meals", max: 8 },
  cook_lunch_dinner_separately: { label: "Ability to cook different meals for lunch and dinner", max: 8 },
  disliked_foods: { label: "Disliked or excluded foods", max: 1000 },
  two_day_food_intake_log: { label: "Recent two-day food intake log", max: 4000 },
  daily_energy_levels: { label: "Daily energy levels", max: 32 },
  daily_water_intake: { label: "Daily water intake (liters)", max: 8, minValue: 0, maxValue: 100 },
  average_nightly_sleep_hours: { label: "Average nightly sleep hours", max: 8, minValue: 0, maxValue: 24 },
  daily_activity_level: { label: "Daily physical activity level", max: 32 },
  workout_frequency: { label: "Workout/exercise frequency", max: 16 },
  waist_cm: { label: "Waist", max: 16, minValue: 1, maxValue: 500 },
  hip_cm: { label: "Hips", max: 16, minValue: 1, maxValue: 500 },
  chest_cm: { label: "Chest", max: 16, minValue: 1, maxValue: 500 },
  allergies: { label: "Food allergies", max: 1000 },
  dietary_restrictions: { label: "Dietary restrictions", max: 1000 },
  food_preferences: { label: "Most enjoyed foods", max: 1000 },
} as const;

export const intakeChoices = {
  gender: ["Male", "Female", "Other"],
  diabetes: ["Yes", "No"],
  diabetes_type: ["Type 1", "Type 2", "Gestational", "Other"],
  dietary_preference: ["Vegetarian", "Non-vegetarian"],
  daily_energy_levels: ["Low", "Medium", "High"],
  daily_activity_level: ["Low", "Medium", "High"],
  can_cook_daily: ["Yes", "No"],
  meal_complexity: ["Simple", "Elaborate"],
  repeat_meals: ["Yes", "No"],
  cook_lunch_dinner_separately: ["Yes", "No"],
  diabetes_insulin_use: ["Yes", "No"],
  meal_types: ["Breakfast", "Lunch", "Snack", "Dinner"],
} as const;

export type IntakeField = keyof typeof intakeFields;
export type IntakeAnswers = Partial<Record<IntakeField, string>>;
export type IntakeChoiceField = keyof typeof intakeChoices;

export class IntakeAnswerError extends Error {}

export function parseIntakeAnswers(value: unknown): IntakeAnswers {
  if (!isObject(value) || Object.keys(value).some(key => !Object.hasOwn(intakeFields, key))) {
    throw new IntakeAnswerError("Supply only the intake form fields.");
  }

  const answers: IntakeAnswers = {};
  for (const field of Object.keys(intakeFields) as IntakeField[]) {
    const raw = value[field];
    if (raw === undefined) continue;
    if (typeof raw !== "string" || raw.length > intakeFields[field].max) {
      throw new IntakeAnswerError(`${intakeFields[field].label} is invalid or too long.`);
    }
    if (raw.trim()) answers[field] = raw.trim();
  }
  return answers;
}

export function intakeAge(value: string, today: Date): number {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) throw invalidBirthDate();
  const birth = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(birth.getTime()) || birth.toISOString().slice(0, 10) !== value) {
    throw invalidBirthDate();
  }
  let age = today.getUTCFullYear() - birth.getUTCFullYear();
  if (today.getUTCMonth() < birth.getUTCMonth() ||
      (today.getUTCMonth() === birth.getUTCMonth() && today.getUTCDate() < birth.getUTCDate())) {
    age--;
  }
  if (age < 1 || age > 120) throw invalidBirthDate();
  return age;
}

function invalidBirthDate(): IntakeAnswerError {
  return new IntakeAnswerError("Enter a valid date of birth for an age from 1 to 120.");
}

export function ageRequiresGuardian(answers: IntakeAnswers, today: Date): boolean {
  const entered = answers.age;
  const birthDate = answers.date_of_birth;
  if (entered !== undefined && (!/^\d{1,3}$/.test(entered) || Number(entered) < 1 || Number(entered) > 120)) {
    throw new IntakeAnswerError("Enter a whole age from 1 to 120.");
  }
  const birthAge = birthDate === undefined ? undefined : intakeAge(birthDate, today);
  return (entered !== undefined && Number(entered) < 18) ||
    (birthAge !== undefined && birthAge < 18);
}

export function hasLegacyIntakeDetails(answers: IntakeAnswers): boolean {
  if (answers.age !== undefined || answers.date_of_birth !== undefined) return true;
  if (hasCompanyIntakeDetails(answers)) return false;
  // Older forms collected profile details in the intake itself.
  return (["full_name", "contact_email", "contact_phone"] as const)
    .some(field => answers[field] !== undefined);
}

export function validateIntakeSubmission(answers: IntakeAnswers, today = new Date(), healthOnly = false): number {
  const companyForm = hasCompanyIntakeDetails(answers);
  const required = [
    "height_cm", "weight_kg", "medical_history", "allergies",
    "dietary_restrictions", "food_preferences",
    ...(companyForm ? companyFormFields : ["fitness_goals"] as const),
  ] as const;
  for (const field of required) {
    if (!answers[field]) throw new IntakeAnswerError(`${intakeFields[field].label} is required.`);
  }
  if (!healthOnly) validateLegacyIntakeDetails(answers, today);
  if (!healthOnly || companyForm) validateContact(answers);
  validateIntakeChoices(answers);
  validateIntakeMeasurements(answers);
  const bmi = Number(answers.weight_kg) / (Number(answers.height_cm) / 100) ** 2;
  return Math.round(bmi * 10) / 10;
}

function validateLegacyIntakeDetails(answers: IntakeAnswers, today: Date): void {
  for (const field of ["full_name", "age", "date_of_birth"] as const) {
    if (!answers[field]) throw new IntakeAnswerError(`${intakeFields[field].label} is required.`);
  }
  if (!/^\d{1,3}$/.test(answers.age!) || Number(answers.age!) !== intakeAge(answers.date_of_birth!, today)) {
    throw new IntakeAnswerError("Age must match the date of birth you entered.");
  }
}

const companyFormFields = [
  "full_name", "contact_email", "contact_phone", "gender", "current_country",
  "emergency_contact_phone", "package_choice", "dietary_preference", "meal_types",
  "daily_cooking_time", "can_cook_daily", "meal_complexity", "repeat_meals",
  "cook_lunch_dinner_separately", "disliked_foods", "two_day_food_intake_log",
  "daily_energy_levels", "daily_water_intake", "average_nightly_sleep_hours",
  "daily_activity_level", "workout_frequency",
] as const;

function hasCompanyIntakeDetails(answers: IntakeAnswers) {
  return companyFormFields.some(field => field !== "full_name" && field !== "contact_email" &&
    field !== "contact_phone" && answers[field] !== undefined);
}

function validateContact(answers: IntakeAnswers) {
  const { contact_email: email, contact_phone: phone } = answers;
  if (!email && !phone) throw new IntakeAnswerError("Enter a contact email or phone number.");
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new IntakeAnswerError("Enter a valid contact email.");
  }
  if (phone && (!/^\+?[0-9 ().-]+$/.test(phone) ||
      !/^\d{7,15}$/.test(phone.replace(/\D/g, "")))) {
    throw new IntakeAnswerError("Enter a phone number with 7 to 15 digits.");
  }
}

export function validateIntakeChoices(answers: IntakeAnswers): void {
  const single: IntakeChoiceField[] = [
    "gender", "diabetes", "diabetes_type", "dietary_preference", "daily_energy_levels",
    "daily_activity_level", "can_cook_daily", "meal_complexity", "repeat_meals",
    "cook_lunch_dinner_separately", "diabetes_insulin_use",
  ];
  for (const field of single) {
    const value = answers[field];
    if (value === undefined) continue;
    if (!(intakeChoices[field] as readonly string[]).includes(value)) {
      throw new IntakeAnswerError(`${intakeFields[field].label} has an invalid value.`);
    }
  }
  const mealTypes = answers.meal_types;
  if (mealTypes !== undefined) {
    const values = mealTypes.split(",").map(entry => entry.trim()).filter(entry => entry.length > 0);
    if (values.length === 0 ||
        !values.every(value => (intakeChoices.meal_types as readonly string[]).includes(value))) {
      throw new IntakeAnswerError(`${intakeFields.meal_types.label} has an invalid value.`);
    }
  }
}

export function validateIntakeMeasurements(answers: IntakeAnswers): void {
  for (const field of Object.keys(intakeFields) as IntakeField[]) {
    const spec: { label: string; minValue?: number; maxValue?: number } =
        intakeFields[field];
    if (spec.minValue === undefined) continue;
    const value = answers[field];
    if (value === undefined) continue;
    if (!/^\d+(?:\.\d+)?$/.test(value) || Number(value) < spec.minValue || Number(value) > spec.maxValue!) {
      throw new IntakeAnswerError(`${spec.label} must be between ${spec.minValue} and ${spec.maxValue}.`);
    }
  }
}

export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
