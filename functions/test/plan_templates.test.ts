import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { parseTemplateContent, parseTemplateId, PlanTemplateError, planTemplateLimits,
  publicTemplate, publicTemplateSummary } from "../src/plan_templates";

// Fictional content only.

const day = (title = "Breakfast") => ({ meals: [{ title, time: "07:30", note: "Soak oats overnight.",
  items: [{ food_id: "oatmeal-cooked-water", amount: 150 }, { food_id: "dudh-cow", amount_text: "1 cup" }] }] });
const template = (overrides: Record<string, unknown> = {}) => ({
  title: "Test weight-loss week", description: "General template.", days: [day(), day("Early Morning")], ...overrides,
});

describe("plan template content", () => {
  it("accepts catalogue foods, free-text meal names and any day count up to 60", () => {
    const content = parseTemplateContent(template());
    assert.equal(content.title, "Test weight-loss week");
    assert.equal(content.days.length, 2);
    assert.equal(content.days[1]!.meals[0]!.title, "Early Morning");
    assert.equal(parseTemplateContent(template({ days: Array.from({ length: 60 }, () => day()) })).days.length, 60);
    assert.equal(parseTemplateContent(template({ description: undefined })).description, "");
  });

  it("refuses empty, oversized and malformed content", () => {
    for (const overrides of [
      { title: "" }, { title: "x".repeat(planTemplateLimits.titleMaxLength + 1) }, { title: "Bad\u0007" },
      { description: 4 }, { description: "x".repeat(planTemplateLimits.descriptionMaxLength + 1) },
      { days: [] }, { days: Array.from({ length: 61 }, () => day()) }, { days: [{ meals: [] }] },
      { days: [{ meals: [{ title: "", items: [] }] }] },
    ]) {
      assert.throws(() => parseTemplateContent(template(overrides)), AccountInputError, JSON.stringify(overrides));
    }
  });

  it("refuses custom foods, which other dietitians could not use", () => {
    assert.throws(() => parseTemplateContent(template({ days: [{ meals: [{ title: "Lunch",
      items: [{ food_id: `custom-${"a".repeat(64)}`, amount: 30 }] }] }] })), /catalogue foods only/);
  });

  it("refuses contact details anywhere in shared text without echoing them", () => {
    for (const overrides of [
      { title: "Call 9800000000" }, { description: "Mail test@example.com" },
      { days: [{ meals: [{ title: "Lunch 9800000000", items: [] }] }] },
      { days: [{ meals: [{ title: "Lunch", note: "Phone: 01-4000000", items: [] }] }] },
      { days: [{ meals: [{ title: "Lunch", items: [{ food_id: "bhat-cooked", amount_text: "9800000000" }] }] }] },
    ]) {
      assert.throws(() => parseTemplateContent(template(overrides)), (error: Error) =>
        error instanceof AccountInputError && /e-mail addresses and phone numbers/.test(error.message) &&
        !/9800000000|example\.com|4000000/.test(error.message));
    }
  });

  it("validates template IDs", () => {
    assert.equal(parseTemplateId("abc_DEF-1"), "abc_DEF-1");
    for (const value of ["", "a/b", "x".repeat(129), 4, undefined]) {
      assert.throws(() => parseTemplateId(value), AccountInputError);
    }
  });
});

describe("plan template responses", () => {
  const at = Timestamp.fromDate(new Date("2026-12-18T00:00:00Z"));
  const stored = { owner_id: "dietitian-a", owner_name: "Test Dietitian", request_fingerprint: "secret",
    title: "Test", description: "", days: [{ meals: [] }], day_count: 1, meal_count: 0, revision: 3,
    source_template_id: null, created_at: at, updated_at: at };

  it("tells each viewer whether they own the template and never exposes owner IDs or fingerprints", () => {
    const own = publicTemplateSummary("t1", stored, "dietitian-a");
    const other = publicTemplateSummary("t1", stored, "dietitian-b");
    assert.equal(own.is_owner, true);
    assert.equal(other.is_owner, false);
    assert.deepEqual(Object.keys(own).sort(), ["created_at", "day_count", "description", "id", "is_owner",
      "meal_count", "owner_name", "revision", "source_template_id", "title", "updated_at"]);
    assert.deepEqual(publicTemplate("t1", stored, "dietitian-b").days, [{ meals: [] }]);
    assert(!JSON.stringify(publicTemplate("t1", stored, "x")).includes("secret"));
  });
});

describe("plan template policy", () => {
  it("is a dietitian-only permission, including for staff with extra grants", () => {
    for (const role of userRoles) {
      assert.equal(hasPermission(role, "manage_plan_templates"), role === "dietitian");
      assert.equal(hasPermission(role, "manage_plan_templates", true, true, true), role === "dietitian");
    }
  });

  it("maps every template route to the dedicated permission and nothing else", () => {
    for (const [method, path] of [["GET", "/plan-templates"], ["HEAD", "/plan-templates"],
      ["POST", "/plan-templates"], ["GET", "/plan-templates/t1"], ["PATCH", "/plan-templates/t1"],
      ["POST", "/plan-templates/t1/duplicate"], ["POST", "/plan-templates/t1/delete"]]) {
      const access = endpointAccess(method!, path!);
      assert.equal(access?.permission, "manage_plan_templates", `${method} ${path}`);
      assert.equal(access?.resource, "shared_plan_templates");
    }
    for (const [method, path] of [["DELETE", "/plan-templates/t1"], ["PUT", "/plan-templates/t1"],
      ["POST", "/plan-templates/t1/owner"], ["POST", "/plan-templates/t1/transfer"]]) {
      assert.equal(endpointAccess(method!, path!), null, `${method} ${path}`);
    }
  });

  it("audits template changes with dedicated actions and reports 403/404 errors", () => {
    for (const action of ["plan_template.created", "plan_template.updated", "plan_template.duplicated",
      "plan_template.deleted"]) {
      assert((auditActions as readonly string[]).includes(action), action);
    }
    assert.equal(new PlanTemplateError(404, "Template not found.").statusCode, 404);
    assert.equal(new PlanTemplateError(403, "Only the creator.").statusCode, 403);
  });
});
