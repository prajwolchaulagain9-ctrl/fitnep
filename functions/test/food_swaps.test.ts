import assert from "node:assert/strict";
import { it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { customFoodCollection } from "../src/custom_foods";
import { planFoodDetails, resolvePlanFoodItems } from "../src/food_catalogue";
import { approvalRecordId, approvalScope, ApprovalRelationship } from "../src/food_alternative_approvals";
import { discoverAlternatives } from "../src/approved_alternatives";
import { dailyReplacements, foodSwap } from "../src/food_swaps";
import { publishedSchedule } from "../src/client_daily_meals";

const food = (food_id: string, amount = 100) => resolvePlanFoodItems([{ food_id, amount }])[0]!;
const rice = food("bhat-cooked", 200);
const quinoa = food("quinoa-cooked");

it("Given a selected swap, when it is confirmed, then approval is rechecked, changes stay scoped and history keeps both servings",
  { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
    assert.match(process.env.FIRESTORE_EMULATOR_HOST!, /^(localhost|127\.0\.0\.1):\d+$/);
    const app = initializeApp({ projectId: "demo-fitnep" }, "swap-test");
    try {
      const db = getFirestore(app);
      const client = db.collection("users").doc().id;
      const owner = "owner-" + client;
      const time = Timestamp.now();
      const account = { account_status: "active", created_at: time, updated_at: time };
      await db.doc("users/" + client).set({ ...account, role: "client" });
      await db.doc("users/" + owner).set({ ...account, role: "dietitian" });
      await db.doc("client_assignments/" + client).set({ client_id: client, dietitian_id: owner,
        active: true, version: 1, assigned_at: time.toDate().toISOString() });
      const save = async (relationship: ApprovalRelationship) => {
        const ref = approvalScope(db, owner, relationship.kind === "client_exclusion" ? client : undefined)
          .records.doc(approvalRecordId(relationship));
        await ref.set({ ...relationship, dietitian_id: owner, status: "active", revision: 1,
          created_by: owner, updated_by: owner, created_at: time, updated_at: time });
        return ref;
      };
      const plan = db.collection("diet_plans").doc();
      const snapshot = { status: "published", client_id: client, dietitian_id: owner, version: 1,
        created_at: new Date(), published_at: new Date(), days: [{ day: 1, meals: [{ title: "Lunch", items: [rice] }] }] };
      const version = plan.collection("versions").doc("1");
      await version.set(snapshot);
      const intake = db.doc("client_intakes/" + client);
      await intake.set({ status: "submitted", allergies: ["milk"], dietary_restrictions: "None" });
      const lists = db.collection("users/" + owner + "/exchange_lists");
      const approved = lists.doc();
      const list = { name: "Grains", owner_id: owner, revision: 1, status: "active", items: [rice, quinoa, food("dahi-plain")] };
      await approved.set(list);
      await lists.add({ ...list, items: [quinoa, food("dal-cooked")] });
      await lists.add({ ...list, owner_id: "other", items: [rice, food("dal-cooked")] });
      const day = { plan: publishedSchedule(plan.id, (await version.get()).data()!, 0)!.plan,
        day: 1, scheduled_date: "2026-12-31" };
      const identity = { plan_id: plan.id, plan_version: 1, meal_key: "meal-0", scheduled_date: day.scheduled_date };
      const run = (token?: string) => db.runTransaction(tx => foodSwap(db, tx, client, day, identity,
        { index: 0, action: token ? "confirm" : "preview", token }));
      const discover = (foodId: unknown = rice.food_id, portion: unknown = "200 g") => db.runTransaction(tx =>
        discoverAlternatives(db, tx, client, rice.name, portion, foodId));
      assert.deepEqual((await run()).options, []);
      assert.deepEqual((await discover()).foods, []);
      const pair = await save({ kind: "food_approval", original_food_id: rice.food_id,
        alternative_food_id: "brown-rice-long-grain-cooked" });
      const direct = await run();
      assert.equal(direct.options?.[0]?.replacement.food_id, "brown-rice-long-grain-cooked");
      assert.equal((await discover()).foods[0]?.id, "brown-rice-long-grain-cooked");
      await pair.update({ audience_mode: "all_except_selected", audience_client_ids: [client] });
      assert.deepEqual((await discover()).foods, []);
      await assert.rejects(run(direct.options![0]!.token));
      await pair.update({ status: "revoked" });
      await assert.rejects(run(direct.options![0]!.token));
      await save({ kind: "exchange_list_approval", exchange_list_id: approved.id });
      assert.deepEqual((await discover()).foods.map(food => food.id), [quinoa.food_id]);
      assert.deepEqual((await discover("missing-id")).foods, []);
      assert.deepEqual((await discover(null)).foods, []);
      assert.deepEqual((await discover(rice.food_id, "0 g")).foods, []);
      assert.deepEqual((await discover(rice.food_id, "1.4 g")).foods, []);
      assert.deepEqual((await discover(rice.food_id, "200 ml")).foods, []);
      assert.equal((await discover(rice.food_id, "1 bowl")).foods[0]?.suggested_grams, 100);
      const custom = { id: "custom-" + "a".repeat(64), name: rice.name, is_custom: true,
        standard_portion_size: 1, standard_portion_unit: "serving", calories_kcal: 120,
        protein_g: 4, carbohydrates_g: 22, fat_g: 2, allergen_tags: [] };
      const customRef = customFoodCollection(db, owner).doc(custom.id);
      await customRef.set(custom);
      await save({ kind: "food_approval", original_food_id: custom.id, alternative_food_id: quinoa.food_id });
      assert.equal((await discover(custom.id, "2 servings")).foods[0]?.suggested_grams, 200);
      await customRef.update({ status: "archived" });
      assert.deepEqual((await discover(custom.id, "2 servings")).foods, []);
      await customRef.update({ status: "active" });
      const preview = await run();
      assert.equal(preview.options?.length, 1);
      const token = preview.options![0]!.token;
      const read = (date = day.scheduled_date) => db.runTransaction(tx =>
        dailyReplacements(db, tx, client, { ...day, scheduled_date: date }));
      assert.deepEqual(await read(), []);
      for (const incomplete of [undefined, { status: "draft", allergies: [], dietary_restrictions: [] },
        { status: "submitted", allergies: ["milk"] }, { status: "submitted", dietary_restrictions: [] }]) {
        if (incomplete) await intake.set(incomplete);
        else await intake.delete();
        const discovery = await discover();
        const preview = await run();
        assert.deepEqual(discovery.foods, []);
        assert.deepEqual(preview.options, []);
        assert.partialDeepStrictEqual(discovery, { empty_reason: "restriction-information-required" });
        assert.partialDeepStrictEqual(preview, { empty_reason: "restriction-information-required" });
        assert.equal("empty_reason" in await discover(rice.food_id, "0.1 g"), false);
        await assert.rejects(run(token), { code: "restriction-information-required" });
        assert.deepEqual(await read(), []);
      }
      await intake.set({ status: "submitted", allergies: ["milk"], dietary_restrictions: "None" });
      await assert.rejects(run("forged"));
      const exclusion = await save({ kind: "client_exclusion", client_id: client, alternative_food_id: quinoa.food_id });
      assert.deepEqual((await discover()).foods, []);
      await assert.rejects(run(token));
      await exclusion.update({ status: "revoked" });
      await approved.update({ status: "archived" });
      await assert.rejects(run(token));
      await approved.update({ status: "active" });
      await run(token);
      await assert.rejects(run(token));
      assert.equal((await read())[0]?.replacement.amount, 215);
      assert.deepEqual(await read("2027-01-01"), []);
      assert.deepEqual((await version.get()).get("days"), snapshot.days);
      const [parent] = await db.collection("users/" + client + "/food_swap_days").listDocuments();
      const history = await parent!.collection("items/meal-0-0/history").get();
      assert.equal(history.size, 1);
      assert.equal(history.docs[0]!.get("original.food_id"), rice.food_id);
      assert.equal(history.docs[0]!.get("replacement.food_id"), quinoa.food_id);

      // The whole-gram discovery API omits non-gram replacements. Scheduled
      // preview uses their actual unit and still targets the published 258 kcal.
      await save({ kind: "food_approval", original_food_id: rice.food_id, alternative_food_id: custom.id });
      assert.deepEqual((await discover()).foods.map(food => food.id), [quinoa.food_id]);
      await customRef.update({ allergen_tags: ["दूध", "wheat"] });
      assert.deepEqual((await run()).options, []);
      assert.partialDeepStrictEqual(await run(), { empty_reason: "restrictions-conflict" });
      await customRef.update({ allergen_tags: "malformed" });
      assert.partialDeepStrictEqual(await run(), { empty_reason: "restriction-information-required" });
      await customRef.update({ allergen_tags: [] });
      const repeat = (await run()).options![0]!;
      assert.deepEqual(repeat.replacement, { food_id: custom.id, amount: 2.15, kcal: 258, ...planFoodDetails(custom) });
      await customRef.update({ status: "archived" });
      await assert.rejects(run(repeat.token), { code: "swap-unavailable" });
      assert.deepEqual((await run()).options, []);
      await customRef.update({ status: "active" });
      await db.doc("client_assignments/" + client).update({ version: 2 });
      await assert.rejects(run(repeat.token), /no longer available/);
      await run((await run()).options![0]!.token);
      const repeatedHistory = await parent!.collection("items/meal-0-0/history").where("replacement.food_id", "==", custom.id).get();
      assert.equal(repeatedHistory.size, 1);
      assert.equal(repeatedHistory.docs[0]!.get("original.food_id"), quinoa.food_id);
      assert.equal((await read())[0]?.replacement.food_id, custom.id);
      assert.deepEqual((await version.get()).get("days"), snapshot.days);
    } finally {
      await deleteApp(app);
    }
  });
