import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import express, { Request, Response, NextFunction } from "express";
import request from "supertest";
import { AccountInputError, accountFrom } from "../src/account_service";
import { canReadWorkflowRecord, hasPermission, PermissionDeniedError, rolePermissions } from "../src/authorization_policy";
import { isUserRole, userRoles } from "../src/domain";
import { AuthenticationError } from "../src/auth";
import { endpointAccess } from "../src/endpoint_access";
import { createRbacRouter, mergePaymentHistory } from "../src/rbac_http";
import { createNotificationApp } from "../src/http_app";
import { UnconfiguredNotificationRepository } from "../src/notification_repository";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import { parsePlanFoodSelections, resolvePlanFoodItems } from "../src/food_catalogue";
import { foodsMatchingReportedAllergies } from "../src/plan_food_allergies";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { PrivacyPreferencesRepository } from "../src/privacy_preferences_repository";
import {
  isSupportChatSharingRequired, isTransactionContention, runSupportChatTransaction, SupportChatError, supportChatErrors,
  supportChatTransactionAttempts, SupportChatUnavailableError,
} from "../src/support_chat";
import { SupportChatMessageService } from "../src/support_chat_messages";

it("each of the four roles has a distinct dashboard and least-privilege permissions", () => {
  assert.deepEqual([...userRoles].sort(), ["admin", "client", "dietitian", "staff"]);
  for (const role of userRoles) {
    assert(hasPermission(role, "view_" + role + "_dashboard"));
    assert(hasPermission(role, "view_own_profile"));
    assert.equal(hasPermission(role, "manage_user_roles"), role === "admin");
    assert.equal(hasPermission(role, "manage_diet_plans"), role === "dietitian");
    assert.equal(hasPermission(role, "manage_own_quick_replies"), role === "staff" || role === "dietitian");
    assert.equal(hasPermission(role, "view_own_water_intake"), role === "client");
    assert.equal(hasPermission(role, "log_own_water_intake"), role === "client");
    assert.equal(hasPermission(role, "manage_client_water_targets"), role === "dietitian");
    assert.equal(hasPermission(role, "unknown_permission"), false);
  }
  assert.equal(hasPermission("staff", "view_client_records"), true);
});
it("Flutter and backend permission maps agree", () => {
  const dart = readFileSync("../lib/model/authorization/role_permissions.dart", "utf8");
  const quoted = (text: string) => [...text.matchAll(/'([a-z_]+)'/g)].map(match => match[1]!);
  const own = quoted(/static const own = \{([\s\S]*?)\};/.exec(dart)![1]!);
  for (const role of userRoles) {
    const section = new RegExp("FitNepRole\\." + role + ": \\{([\\s\\S]*?)\\}").exec(dart)![1]!;
    assert.deepEqual([...new Set([...own, ...quoted(section)])].sort(), [...new Set(rolePermissions[role])].sort());
  }
});
it("active account records reject missing, empty, multiple, invalid and malformed roles", () => {
  const fields = { full_name: "Client", email: "client@example.test", role: "client",
    account_status: "active", created_at: Timestamp.now(), updated_at: Timestamp.now() };
  for (const role of [null, undefined, "", "CEO", "owner", ["client", "admin"]]) {
    assert.throws(() => accountFrom("user-1", { ...fields, role }), PermissionDeniedError);
  }
  for (const role of userRoles) assert.equal(accountFrom("user-1", { ...fields, role }).role, role);
  assert.throws(() => accountFrom("user-1", { ...fields, account_status: "pending" }), PermissionDeniedError);
});
it("existing and new protected endpoints have centralized permissions", () => {
  for (const [method, path] of [["GET", "/admin/users"], ["PATCH", "/admin/users/client"],
    ["GET", "/admin/audit-logs"], ["PUT", "/admin/clients/client/assignment"],
    ["POST", "/clients/client/diet-plans"], ["GET", "/clients/client/records/nutrition-records"],
    ["GET", "/clients/client/water-intake"], ["POST", "/clients/client/water-intake"],
    ["POST", "/clients/client/water-intake/undo"], ["GET", "/clients/client/engagement"],
    ["GET", "/dietitian/assigned-clients/client/water-target"],
    ["PUT", "/dietitian/assigned-clients/client/water-target"],
    ["GET", "/dietitian/assigned-clients/client/intake"],
    ["PATCH", "/dietitian/assigned-clients/client/intake/review"],
    ["GET", "/dietitian/assigned-clients/client/meal-adherence"],
    ["PATCH", "/notifications/id/read"], ["GET", "/purchases/current"], ["GET", "/conversations/id"]]) {
    assert(endpointAccess(method!, path!), path);
  }
});
it("permission matching follows Express aliases and preserves record-ID casing", () => {
  const expected = endpointAccess("GET", "/admin/users/MixedCase_UID");
  assert.equal(expected?.recordId, "MixedCase_UID");
  for (const path of ["/ADMIN/USERS/MixedCase_UID", "/Admin/Users/MixedCase_UID/"]) {
    assert.deepEqual(endpointAccess("GET", path), expected);
    assert.deepEqual(endpointAccess("HEAD", path), expected);
  }
  assert.equal(endpointAccess("GET", "/admin/users/MixedCase_UID//"), null);
  assert.equal(endpointAccess("POST", "/admin/users"), null);
  assert.equal(endpointAccess("HEAD", "/authorization/check"), null);
  assert.equal(endpointAccess("POST", "/AUTHORIZATION/CHECK/")?.permission, "view_dashboard");
});
it("every registered backend route has a policy, including implicit HEAD handlers", () => {
  const app = createNotificationApp({
    authVerifier: { async verifyIdToken() { throw new Error("This test never authenticates a request."); } },
    notificationRepository: new UnconfiguredNotificationRepository(),
  });
  type Layer = { route?: { path: string; methods: Record<string, boolean> }; handle?: { stack?: Layer[] } };
  let checked = 0;
  const inspect = (layers: Layer[]) => {
    for (const layer of layers) {
      if (layer.route) {
        for (const method of Object.keys(layer.route.methods)) {
          assert(endpointAccess(method.toUpperCase(), layer.route.path), `${method} ${layer.route.path}`);
          if (method === "get") assert(endpointAccess("HEAD", layer.route.path), layer.route.path);
          checked++;
        }
      } else if (layer.handle?.stack) inspect(layer.handle.stack);
    }
  };
  inspect(app._router.stack as Layer[]);
  assert(checked > 30, "Inspect both legacy APIs and the RBAC router.");
});
it("an RBAC handler registered without a policy fails closed before accessing storage", async () => {
  const router = createRbacRouter();
  const usersRoute = router.stack.find((layer: { route?: { path: string } }) => layer.route?.path === "/admin/users");
  const usersHandler = usersRoute?.route?.stack[0]?.handle;
  assert(usersHandler);
  const app = express();
  // Reuse the real handler under an unconfigured server-side alias. There is
  // no auth fixture or account store to accidentally grant this request access.
  app.get("/unconfigured-rbac-route", usersHandler);
  app.use((error: unknown, _request: Request, response: Response, _next: NextFunction) => {
    response.status(error instanceof PermissionDeniedError ? 403 : 500).json({
      code: error instanceof PermissionDeniedError ? "permission-denied" : "unexpected-error",
    });
  });
  const denied = await request(app).get("/unconfigured-rbac-route");
  assert.equal(denied.status, 403);
  assert.equal(denied.body.code, "permission-denied");
});
it("record ownership uses the specific workflow schema without granting a sender access to others' financial data", () => {
  const staff = { uid: "staff", role: "staff" as const };
  const data = { sender_id: "staff", recipient_id: "client", assignee_id: "client", participant_ids: ["client", "other"] };
  assert.equal(canReadWorkflowRecord(staff, "payments", data), false);
  assert.equal(canReadWorkflowRecord(staff, "tasks", data), false);
  assert.equal(canReadWorkflowRecord(staff, "conversations", data), false);
  assert.equal(canReadWorkflowRecord(staff, "messages", data), true);
  assert.equal(canReadWorkflowRecord({ uid: "client", role: "client" }, "payments", data), true);
  assert.equal(canReadWorkflowRecord({ uid: "ceo", role: "admin" }, "payments", data), true);
});

describe("food catalogue search", () => {
  const app = createNotificationApp({
    authVerifier: {
      async verifyIdToken(token) {
        if (token === "unverified-dietitian") {
          return { uid: token, role: "dietitian", emailVerified: false };
        }
        if (!isUserRole(token)) throw new AuthenticationError("Invalid token.");
        return { uid: token, role: token, emailVerified: true };
      },
    },
    notificationRepository: new UnconfiguredNotificationRepository(),
  });
  const search = () => request(app).get("/food-catalogue").set("Authorization", "Bearer dietitian");

  it("finds the same food by English name, Romanized spelling and Nepali script", async () => {
    const chiura = foodCatalogueSeed.find(food => food.id === "chiura-taichin");
    assert(chiura);
    for (const text of ["Beaten Rice", "  CHURA  ", "चिउरा", "चिउ", "chura rice"]) {
      const result = await search().query({ search: text }).expect(200);
      assert.deepEqual(result.body.data.foods, [chiura], text);
    }
  });

  it("ranks exact aliases above broader matches and distinguishes preparations", async () => {
    const yogurt = await search().query({ search: "yogurt" }).expect(200);
    assert.deepEqual(yogurt.body.data.foods.map((food: { id: string }) => food.id),
      ["dahi-plain", "greek-yogurt-plain-nonfat"]);
    const oats = await search().query({ search: "water oatmeal" }).expect(200);
    assert.equal(oats.body.data.foods.length, 1);
    assert.equal(oats.body.data.foods[0].id, "oatmeal-cooked-water");
    const pasta = await search().query({ search: "WHOLE WHEAT pasta" }).expect(200);
    assert.equal(pasta.body.data.foods[0].id, "whole-wheat-pasta-cooked");
  });

  it("browses the catalogue for a blank query and returns an empty list when nothing matches", async () => {
    const browse = await search().query({ search: "   " }).expect(200);
    assert.equal(browse.body.data.foods.length, foodCatalogueSeed.length);
    for (const text of ["no such catalogue food", "---"]) {
      const result = await search().query({ search: text }).expect(200);
      assert.deepEqual(result.body.data.foods, []);
    }
  });

  it("rejects malformed search parameters and requires a verified dietitian", async () => {
    await search().query({ search: "x".repeat(121) }).expect(400);
    await search().query("search=dal&search=rice").expect(400);
    await request(app).get("/food-catalogue").expect(401);
    for (const token of ["client", "staff", "admin", "unverified-dietitian"]) {
      await request(app).get("/food-catalogue").set("Authorization", `Bearer ${token}`).expect(403);
    }
  });

  it("keeps the meal library to signed-in, verified dietitians", async () => {
    const routes = [["get", "/meal-library"], ["post", "/meal-library"], ["patch", "/meal-library/meal-1"],
      ["post", "/meal-library/meal-1/archive"], ["post", "/meal-library/meal-1/restore"]] as const;
    for (const [method, path] of routes) {
      await request(app)[method](path).send({}).expect(401);
      for (const token of ["client", "staff", "admin", "unverified-dietitian"]) {
        await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({}).expect(403);
      }
    }
    assert.equal(hasPermission("dietitian", "manage_meal_library"), true);
    await request(app).delete("/meal-library/meal-1").set("Authorization", "Bearer dietitian").expect(404);
  });

  it("keeps exchange lists to signed-in, verified dietitians", async () => {
    const routes = [["get", "/exchange-lists"], ["post", "/exchange-lists"], ["patch", "/exchange-lists/list-1"],
      ["post", "/exchange-lists/list-1/archive"], ["post", "/exchange-lists/list-1/restore"]] as const;
    for (const [method, path] of routes) {
      await request(app)[method](path).send({}).expect(401);
      for (const token of ["client", "staff", "admin", "unverified-dietitian"]) {
        await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({}).expect(403);
      }
    }
    assert.equal(hasPermission("dietitian", "manage_exchange_lists"), true);
    await request(app).delete("/exchange-lists/list-1").set("Authorization", "Bearer dietitian").expect(404);
  });
});

it("validates assigned amounts and takes food labels and units from the catalogue", () => {
  assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections([{ food_id: "bhat-cooked", amount: 150.5 }])), [
    { food_id: "bhat-cooked", name: "Bhat (cooked rice)", amount: 150.5, unit: "g",
      nutrition: { standard_portion_size: 100, calories_kcal: 129, protein_g: 2.5, carbohydrates_g: 29.4, fat_g: 0.17 } },
  ]);
  assert.deepEqual(resolvePlanFoodItems([]), []);
  for (const invalid of [
    null, {}, [null], [{ food_id: "unknown", amount: 150 }],
    [{ food_id: "bhat-cooked", amount: 0 }], [{ food_id: "bhat-cooked", amount: Infinity }],
    [{ food_id: "bhat-cooked", amount: "150" }],
    [{ food_id: "bhat-cooked", amount: 150, unit: "kg" }],
    [{ food_id: "bhat-cooked", amount: 150, nutrition: { calories_kcal: 0 } }],
    [{ food_id: "bhat-cooked", amount: 150, refresh_nutrition: "true" }],
  ]) assert.throws(() => resolvePlanFoodItems(parsePlanFoodSelections(invalid)), AccountInputError);
});

it("validates optional meal slots and uses each portion's own slot for a reused custom food", () => {
  const food_id = `custom-${"a".repeat(64)}`;
  const custom = { food_id, name: "Soup", unit: "ml", amount: 100,
    allergen_tags: ["milk"], slot: { day: 2, meal: "dinner" as const },
    nutrition: { standard_portion_size: 100, calories_kcal: 0, protein_g: null, carbohydrates_g: 0, fat_g: 0 } };
  const selections = [
    { food_id, amount: 150, slot: { day: 1, meal: "lunch" } },
    { food_id, amount: 75 },
  ];
  assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections(selections), new Map(), [custom]),
    selections.map(selection => ({ ...selection, name: "Soup", unit: "ml", allergen_tags: ["milk"], nutrition: custom.nutrition })));
  for (const slot of [null, { day: 1 }, { day: 0, meal: "lunch" }, { day: 16, meal: "lunch" },
    { day: 1.5, meal: "lunch" }, { day: 1, meal: "brunch" }]) {
    assert.throws(() => parsePlanFoodSelections([{ food_id, amount: 100, slot }]), AccountInputError);
  }
});

it("retains an existing nutrition reference when a catalogue food changes or disappears", () => {
  const nutrition = { standard_portion_size: 1, calories_kcal: 75, protein_g: 1, carbohydrates_g: 20, fat_g: 0 };
  const saved = ["bhat-cooked", "retired-food"].map(food_id => ({
    food_id, name: "Saved food", amount: 1, unit: "serving", nutrition,
  }));
  const selections = saved.map(({ food_id }) => ({ food_id, amount: 1.5 }));
  assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections(selections), new Map(), saved),
    saved.map(food => ({ ...food, amount: 1.5 })));
  const { nutrition: _, ...legacy } = saved[0]!;
  assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections([selections[0]]), new Map(), [legacy]),
    [{ ...legacy, amount: 1.5 }]);
  const refresh = parsePlanFoodSelections([{ ...selections[0], refresh_nutrition: true }]);
  const complete = { ...saved[0]!, unit: "g" };
  const unmatchedUnit = { ...saved[0]!, nutrition: { ...nutrition, fat_g: null } };
  for (const oldFood of [complete, unmatchedUnit]) {
    assert.throws(() => resolvePlanFoodItems(refresh, new Map(), [oldFood]), AccountInputError);
  }
});

it("matches complete allergen names in multilingual intake answers", () => {
  const foods = ["dahi-plain", "phapar-flour", "peanuts-roasted", "walnut-kernels", "egg-hard-boiled"]
    .map(food_id => ({ food_id, name: food_id, unit: "g", amount: 100 }));
  assert.deepEqual(foodsMatchingReportedAllergies(foods, ["Dairy, groundnuts; अण्डा"]),
    ["dahi-plain", "peanuts-roasted", "egg-hard-boiled"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "Buckwheat"), ["phapar-flour"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "Tree nuts"), ["walnut-kernels"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, ["Eggplant", "None"]), []);
});

it("prefers a specific ingredient phrase and recognizes generic nut and custom tags", () => {
  const foods = ["peanuts-roasted", "almonds-plain", "prawn-raw", "rohu-raw", "dahi-plain"]
    .map(food_id => ({ food_id, name: food_id, unit: "g", amount: 100 }));
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "भुइँ बदाम, झिँगे माछा"), ["peanuts-roasted", "prawn-raw"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "Nuts and दही"), ["peanuts-roasted", "almonds-plain", "dahi-plain"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "Tree nuts and fish"), ["almonds-plain", "rohu-raw"]);
  assert.deepEqual(foodsMatchingReportedAllergies(foods, "Almond milk"), ["almonds-plain"]);
  const custom = { ...foods[0]!, food_id: "custom-fruit", name: "Custom fruit", allergen_tags: ["dragon fruit"] };
  assert.deepEqual(foodsMatchingReportedAllergies([custom], "Dragon fruit"), ["Custom fruit"]);
});

it("admin payment history marks only real payment records as openable", () => {
  const receipt = (id: string, status: string) => ({
    id, created_at: "2026-11-01T00:00:00.000Z", amount_npr: 4500, status, package: { name: "Standard" },
  });
  const legacy = [
    { id: "pay_old_1", date: "2026-01-01T00:00:00.000Z", amount: 3000, status: "overdue", description: "Monthly" },
    { id: "pay_new", date: "2026-11-01T00:00:00.000Z", amount: 4500, status: "paid", description: "Duplicate" },
  ];
  const history = mergePaymentHistory([receipt("pay_new", "verified"), receipt("pay_2", "pending")], legacy);
  assert.deepEqual(history.map(entry => (entry as { id: string }).id), ["pay_new", "pay_2", "pay_old_1"]);
  assert.deepEqual(history[0], {
    id: "pay_new", date: "2026-11-01T00:00:00.000Z", amount: 4500, status: "paid", description: "Standard", source: "payment",
  });
  assert.equal((history[1] as { status: string; source: string }).status, "pending");
  assert.equal((history[1] as { source: string }).source, "payment");
  // Older client-profile entries are passed through unchanged, with no marker.
  assert.deepEqual(history[2], legacy[0]);
  assert.equal("source" in (history[2] as object), false);
  assert.deepEqual(mergePaymentHistory([], [null, legacy[0]]), [null, legacy[0]]);
});

describe("Support Chat permission and error plumbing (B4 step 1)", () => {
  const chatRoutes = [["get", "/support-chat/client"], ["get", "/support-chat/client/messages"],
    ["post", "/support-chat/client/messages"], ["post", "/support-chat/client/attachments"],
    ["post", "/support-chat/client/escalation/in-progress"],
    ["patch", "/support-chat/client/preferences"],
    ["patch", `/support-chat/client/messages/${"a".repeat(64)}`],
    ["get", `/support-chat/client/attachments/${"a".repeat(64)}`]] as const;
  const tokenApp = (privacyPreferencesRepository?: PrivacyPreferencesRepository) => createNotificationApp({
    authVerifier: {
      async verifyIdToken(token) {
        const unverified = /^unverified-(.+)$/.exec(token)?.[1];
        if (unverified && isUserRole(unverified)) return { uid: token, role: unverified, emailVerified: false };
        if (!isUserRole(token)) throw new AuthenticationError("Invalid token.");
        return { uid: token, role: token, emailVerified: true };
      },
    },
    notificationRepository: new UnconfiguredNotificationRepository(),
    ...(privacyPreferencesRepository ? { privacyPreferencesRepository } : {}),
  });

  it("grants Support Chat to clients, staff and dietitians, with record-level checks in the service", () => {
    for (const role of userRoles) {
      assert.equal(hasPermission(role, "use_support_chat"), role === "client" || role === "staff" || role === "dietitian", role);
    }
    // Staff grants never add or remove it.
    assert.equal(hasPermission("dietitian", "use_support_chat", true, true, true), true);
    assert.equal(hasPermission("admin", "use_support_chat", true, true, true), false);
    for (const [method, path] of [["GET", "/support-chat/Client_1"], ["GET", "/support-chat/Client_1/messages"],
      ["POST", "/support-chat/Client_1/messages"], ["POST", "/support-chat/Client_1/attachments/"],
      ["GET", "/support-chat/Client_1/attachments/file"], ["HEAD", "/support-chat/Client_1/attachments/file/"],
      ["HEAD", "/support-chat/Client_1/messages/"], ["PATCH", "/support-chat/Client_1/messages/message-1"],
      ["PATCH", "/support-chat/Client_1/preferences"]]) {
      assert.deepEqual(endpointAccess(method!, path!),
        { permission: "use_support_chat", resource: "support_chat", recordId: "Client_1" }, `${method} ${path}`);
    }
    for (const [method, path] of [["POST", "/support-chat/client"], ["PATCH", "/support-chat/client/messages"],
      ["DELETE", "/support-chat/client/messages"], ["GET", "/support-chat/client/messages/message-1"],
      ["GET", "/support-chat"],
      ["DELETE", "/support-chat/client/messages/message-1"], ["POST", "/support-chat/client/messages/message-1/delete"]]) {
      assert.equal(endpointAccess(method!, path!), null, `${method} ${path}`);
    }
    // The legacy workflow routes keep their own permission.
    assert.equal(endpointAccess("GET", "/conversations/client")?.permission, "view_own_workflow");
    assert.equal(endpointAccess("GET", "/messages/message-1")?.permission, "view_own_workflow");
  });

  it("refuses signed-out, admin and unverified callers before any Support Chat route", async () => {
    const app = tokenApp();
    for (const [method, path] of chatRoutes) {
      await request(app)[method](path).send({}).expect(401);
      for (const token of ["admin", "unverified-client", "unverified-staff"]) {
        const denied = await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({}).expect(403);
        assert.equal(denied.body.code, "permission-denied", `${token} ${method} ${path}`);
      }
      // Clients and staff pass the permission check and reach the routes, which, with no database
      // in this app, report the backend unavailable.
      for (const token of ["client", "staff"]) {
        await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({}).expect(503);
      }
    }
  });

  it("rejects legacy and HTTP DELETE requests for Support Chat messages, for every role", async () => {
    const app = tokenApp();
    const message = `/support-chat/client/messages/${"a".repeat(64)}`;
    const attempts = [["post", message + "/delete"], ["post", message + "/delete/"], ["post", message.toUpperCase() + "/DELETE"],
      ["delete", message], ["delete", "/support-chat/client/messages"],
      ["delete", "/support-chat/client"]] as const;
    for (const [method, path] of attempts) {
      await request(app)[method](path).send({ scope: "everyone" }).expect(401);
      for (const token of userRoles) for (const scope of ["me", "everyone"]) {
        const refused = await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({ scope });
        assert.equal(refused.status, 404, `${token} ${method} ${path}`);
        assert.deepEqual(refused.body, { error: "Endpoint not found." });
      }
    }
  });

  it("refuses to delete a Support Chat message for everyone, for every role, before reading or writing anything", async () => {
    let audits = 0;
    const db = new Proxy({}, { get: () => assert.fail("The database must not be used.") });
    const chat = new SupportChatMessageService(db as never, { appendInTransaction: () => String(++audits) });
    for (const role of userRoles) {
      const expected = role === "client" || role === "staff" ? AccountInputError : PrivateRecordAuthorizationError;
      for (const extra of [{}, { scope: "everyone" }, { text: "Bye" }]) {
        await assert.rejects(chat.changeMessage({ uid: "client", role, emailVerified: true }, "client", "a".repeat(64),
          { action: "delete", ...extra }, "request-1"), expected, role);
      }
    }
    assert.equal(audits, 0);
  });

  it("defines the Support Chat errors with stable codes, statuses and Retry-After values", () => {
    const cases: [SupportChatError, number, string, number | undefined][] = [
      [supportChatErrors.locked(), 409, "support-chat-locked", undefined],
      [supportChatErrors.requestConflict(), 409, "request-conflict", undefined],
      [supportChatErrors.rateLimited(12.2), 429, "rate-limited", 13],
      [supportChatErrors.rateLimited(0), 429, "rate-limited", 1],
      [supportChatErrors.busy(), 503, "support-chat-busy", 1],
      [new SupportChatUnavailableError(), 503, "unavailable", undefined],
    ];
    for (const [error, status, code, retryAfter] of cases) {
      assert(error instanceof SupportChatError);
      assert.equal(error.statusCode, status);
      assert.equal(error.code, code);
      assert.equal(error.retryAfterSeconds, retryAfter);
    }
    assert.equal(new SupportChatUnavailableError().message, "Support Chat is temporarily unavailable.");
  });

  it("maps only contention to support-chat-busy, never to rate-limited, with bounded attempts", async () => {
    assert.equal(supportChatTransactionAttempts, 5);
    for (const code of [10, "aborted", "ABORTED"]) assert.equal(isTransactionContention({ code }), true);
    for (const value of [{ code: 4 }, { code: 14 }, { code: "resource-exhausted" }, new Error("x"), null, undefined]) {
      assert.equal(isTransactionContention(value), false);
    }
    const options: unknown[] = [];
    const db = (outcome: () => unknown) => ({
      runTransaction: (async (update: unknown, settings: unknown) => {
        options.push(settings);
        void update;
        return outcome();
      }) as never,
    });
    assert.equal(await runSupportChatTransaction(db(() => "saved"), async () => "unused"), "saved");
    assert.deepEqual(options, [{ maxAttempts: 5 }]);
    await assert.rejects(runSupportChatTransaction(db(() => { throw Object.assign(new Error("aborted"), { code: 10 }); }),
      async () => null), (error: unknown) => error instanceof SupportChatError && error.code === "support-chat-busy" &&
      error.statusCode === 503);
    const limited = supportChatErrors.rateLimited(30);
    await assert.rejects(runSupportChatTransaction(db(() => { throw limited; }), async () => null),
      (error: unknown) => error === limited);
    const other = Object.assign(new Error("unavailable"), { code: 14 });
    await assert.rejects(runSupportChatTransaction(db(() => { throw other; }), async () => null),
      (error: unknown) => error === other);
  });

  it("tells only a client on a Support Chat route that Support Chat consent is off", () => {
    const consentOff = new PrivateRecordAuthorizationError("off", "shareSupportChat");
    assert.equal(isSupportChatSharingRequired("client", "use_support_chat", consentOff), true);
    assert.equal(isSupportChatSharingRequired("staff", "use_support_chat", consentOff), false);
    assert.equal(isSupportChatSharingRequired("client", "collect_own_records", consentOff), false);
    assert.equal(isSupportChatSharingRequired("client", "use_support_chat",
      new PrivateRecordAuthorizationError("off", "shareMealPhotos")), false);
    assert.equal(isSupportChatSharingRequired("client", "use_support_chat", new PrivateRecordAuthorizationError()), false);
    assert.equal(isSupportChatSharingRequired(undefined, undefined, consentOff), false);
  });

  it("sends Support Chat errors from the central handler with their status, code and Retry-After", async () => {
    let failure: unknown;
    const repository = { getForClient: async () => { throw failure; } } as unknown as PrivacyPreferencesRepository;
    const app = tokenApp(repository);
    const get = () => request(app).get("/privacy/preferences").set("Authorization", "Bearer client");
    for (const [error, status, code, retryAfter] of [
      [supportChatErrors.rateLimited(7), 429, "rate-limited", "7"],
      [supportChatErrors.busy(), 503, "support-chat-busy", "1"],
      [supportChatErrors.locked(), 409, "support-chat-locked", undefined],
      [new SupportChatUnavailableError(), 503, "unavailable", undefined],
    ] as const) {
      failure = error;
      const response = await get().expect(status);
      assert.deepEqual(response.body, { code, error: error.message });
      assert.equal(response.headers["retry-after"], retryAfter);
    }
    // Off a Support Chat route, a Support Chat consent refusal stays a generic denial.
    failure = new PrivateRecordAuthorizationError("off", "shareSupportChat");
    assert.equal((await get().expect(403)).body.code, "permission-denied");
  });
});

it("reports meal-adherence consent independently from other private-record denials", async () => {
  const app = createNotificationApp({
    authVerifier: {
      async verifyIdToken(token) {
        if (token !== "dietitian") throw new AuthenticationError("Invalid token.");
        return { uid: "dietitian", role: "dietitian", emailVerified: true };
      },
    },
    notificationRepository: new UnconfiguredNotificationRepository(),
    privateRecordsStore: {
      async readResource() {
        throw new PrivateRecordAuthorizationError("Meal adherence sharing is off.", "shareMealAdherence");
      },
    } as never,
  });
  const response = await request(app)
    .get("/dietitian/assigned-clients/client/meal-adherence")
    .set("Authorization", "Bearer dietitian")
    .expect(403);
  assert.deepEqual(response.body, {
    code: "meal-adherence-sharing-required",
    error: "Ask the client to enable Share meal adherence in Privacy preferences.",
  });
});
