import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { ageRequiresGuardian, hasLegacyIntakeDetails, intakeAge, parseIntakeAnswers, validateIntakeSubmission } from "../src/client_intake_answers";
import {
  ClientIntakeRecord,
  ClientIntakeRepository,
  ClientIntakeReviewContext,
  ClientIntakeReviewUpdate,
  ClientIntakeService,
} from "../src/client_intake_service";
import { AuthenticatedUser } from "../src/domain";

const dietitian: AuthenticatedUser = {
  uid: "dietitian-1",
  role: "dietitian",
};

describe("US 12 client intake answers", () => {
  const today = new Date("2026-11-26T12:00:00Z");
  const answers = {
    full_name: "Test Client", age: "16", date_of_birth: "2010-11-26",
    contact_email: "client@example.test", contact_phone: "+977 9800000000",
    gender: "Male", current_country: "Nepal", emergency_contact_phone: "+977 9800000001",
    package_choice: "basic", height_cm: "175", weight_kg: "70",
    fitness_goals: "Build endurance", medical_history: "None",
    medications: "None", diabetes: "No",
    allergies: "None", dietary_restrictions: "None", food_preferences: "Rice",
    dietary_preference: "Vegetarian", meal_types: "Breakfast, Lunch",
    daily_cooking_time: "2", can_cook_daily: "Yes", meal_complexity: "Simple",
    repeat_meals: "Yes", cook_lunch_dinner_separately: "No",
    disliked_foods: "None",
    two_day_food_intake_log: "Sample routine", daily_energy_levels: "Medium",
    daily_water_intake: "2", average_nightly_sleep_hours: "7",
    daily_activity_level: "High", workout_frequency: "3",
  };

  it("supports a partial draft and accepts an explicit None on submission", () => {
    assert.deepEqual(parseIntakeAnswers({ allergies: "  None  ", full_name: "   " }),
      { allergies: "None" });
    assert.equal(validateIntakeSubmission(parseIntakeAnswers(answers), today), 22.9);
    assert.throws(() => validateIntakeSubmission({ ...answers, allergies: "" }, today), /allergies is required/i);
  });

  it("uses the existing profile birth date and requires an explicit medication and diabetes response", () => {
    const { age: _age, date_of_birth: _birthDate, ...company } = answers;
    assert.equal(hasLegacyIntakeDetails(company), false);
    assert.equal(validateIntakeSubmission(company, today, true), 22.9);
    assert.throws(() => validateIntakeSubmission({ ...company, medications: undefined }, today, true), /Medications is required/);
    assert.throws(() => validateIntakeSubmission({ ...company, diabetes: undefined }, today, true), /Diabetes is required/);
  });

  it("allows optional contact and lifestyle answers and validates supplied choices", () => {
    assert.doesNotThrow(() => validateIntakeSubmission(parseIntakeAnswers(answers), today));
    assert.throws(() => validateIntakeSubmission({ ...answers, gender: "X" }, today), /Gender has an invalid value/);
    assert.equal(validateIntakeSubmission({
      height_cm: answers.height_cm, weight_kg: answers.weight_kg,
      medical_history: "None", medications: "None", diabetes: "No",
      allergies: "None", dietary_restrictions: "None",
    }, today, true), 22.9);
    assert.throws(() => validateIntakeSubmission({ ...answers, meal_types: "Snack, Pizza" }, today), /Preferred meal types has an invalid value/);
    assert.doesNotThrow(() => validateIntakeSubmission({ ...answers, diabetes: "No", dietary_preference: "Vegetarian", can_cook_daily: "Yes", meal_complexity: "Simple", repeat_meals: "Yes", cook_lunch_dinner_separately: "No", diabetes_insulin_use: "No" }, today));
  });

  it("lets a diabetic client submit without diabetes-specific answers", () => {
    const { age: _age, date_of_birth: _birthDate, ...company } = answers;
    const diabetic = parseIntakeAnswers({ ...company, diabetes: "Yes" });
    assert.doesNotThrow(() => validateIntakeSubmission(diabetic, today, true));
    assert.throws(() => validateIntakeSubmission({ ...diabetic, diabetes_type: "Type 3" }, today, true), /Diabetes type has an invalid value/);
  });

  it("uses both age and birth date to determine guardian eligibility", () => {
    assert.equal(ageRequiresGuardian({ age: "17" }, today), true);
    assert.equal(ageRequiresGuardian({ age: "18", date_of_birth: "2008-11-27" }, today), true);
    assert.equal(ageRequiresGuardian({ age: "18", date_of_birth: "2008-11-26" }, today), false);
    assert.throws(() => validateIntakeSubmission({ ...answers, age: "18" }, today), /match the date of birth/);
    assert.throws(() => intakeAge("2010-02-29", today), /valid date of birth/);
  });

  it("rejects invalid measurements and fields controlled by the server", () => {
    assert.throws(() => validateIntakeSubmission({ ...answers, height_cm: "301" }, today), /Height/);
    assert.throws(() => validateIntakeSubmission({ ...answers, waist_cm: "0" }, today), /Waist/);
    assert.doesNotThrow(() => validateIntakeSubmission({ ...answers, contact_email: undefined }, today));
    assert.throws(
      () => validateIntakeSubmission({ ...answers, contact_email: undefined, contact_phone: undefined }, today),
      /contact email or phone/,
    );
    assert.throws(() => parseIntakeAnswers({ ...answers, bmi: "2.5", client_id: "another-client" }), /only the intake/);
  });
});

describe("client intake review service", () => {
  it("saves reviewed as the intake status", async () => {
    const repository = new FakeClientIntakeRepository();
    const service = new ClientIntakeService(repository);

    const intake = await service.updateAssignedClientIntakeReview(
      dietitian,
      "client-1",
      { action: "reviewed" },
      "request-reviewed",
    );

    assert.equal(repository.saved?.action, "reviewed");
    assert.equal(repository.saved?.status, "reviewed");
    assert.equal(intake.status, "reviewed");
  });

  it("saves missing information as information requested", async () => {
    const repository = new FakeClientIntakeRepository();
    const service = new ClientIntakeService(repository);

    const intake = await service.updateAssignedClientIntakeReview(
      dietitian,
      "client-1",
      {
        action: "missing_information",
        note: " Please provide the current medication dosage. ",
      },
      "request-missing",
    );

    assert.equal(repository.saved?.action, "missing_information");
    assert.equal(repository.saved?.status, "information_requested");
    assert.equal(
      repository.saved?.note,
      "Please provide the current medication dosage.",
    );
    assert.equal(intake.status, "information_requested");
  });

  it("saves clarification as information requested", async () => {
    const repository = new FakeClientIntakeRepository();
    const service = new ClientIntakeService(repository);

    await service.updateAssignedClientIntakeReview(
      dietitian,
      "client-1",
      {
        action: "clarification_requested",
        note: "Please clarify the allergy reaction.",
      },
      "request-clarification",
    );

    assert.equal(repository.saved?.action, "clarification_requested");
    assert.equal(repository.saved?.status, "information_requested");
  });
});

class FakeClientIntakeRepository implements ClientIntakeRepository {
  saved: ClientIntakeReviewUpdate | null = null;

  async getForAssignedDietitian(): Promise<ClientIntakeRecord> {
    return this.record();
  }

  async updateReviewForAssignedDietitian(
    _clientId: string,
    _dietitianId: string,
    review: ClientIntakeReviewUpdate,
    _context: ClientIntakeReviewContext,
  ): Promise<ClientIntakeRecord> {
    this.saved = review;
    return this.record();
  }

  private record(): ClientIntakeRecord {
    return {
      clientId: "client-1",
      allergies: [],
      medicalConditions: [],
      sections: [],
      submittedAt: "2026-11-20T08:00:00.000Z",
      updatedAt: null,
      status: this.saved?.status ?? "submitted",
      review: {
        action: this.saved?.action ?? null,
        note: this.saved?.note ?? null,
        updatedAt: this.saved === null ? null : "2026-11-25T10:00:00.000Z",
      },
    };
  }
}
