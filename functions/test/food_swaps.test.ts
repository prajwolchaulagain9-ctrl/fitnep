import assert from "node:assert/strict";
import { it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { resolvePlanFoodItems } from "../src/food_catalogue";
import { approvalRecordId, approvalScope, ApprovalRelationship } from "../src/food_alternative_approvals";
import { discoverAlternatives } from "../src/approved_alternatives";
import { dailyReplacements, foodSwap } from "../src/food_swaps";
import { publishedSchedule } from "../src/client_daily_meals";

const food = (food_id: string, amount = 100) => resolvePlanFoodItems([{ food_id, amount }])[0]!;
const rice = food("bhat-cooked", 200);
const quinoa = food("quinoa-cooked");

it("revalidates approval, scopes changes, and preserves both servings in history",
  { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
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
      await db.doc("client_intakes/" + client).set({ status: "submitted", allergies: ["milk"] });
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
      const discover = () => db.runTransaction(tx =>
        discoverAlternatives(db, tx, client, rice.name, "200 g", rice.food_id));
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
      const preview = await run();
      assert.equal(preview.options?.length, 1);
      const token = preview.options![0]!.token;
      const read = (date = day.scheduled_date) => db.runTransaction(tx =>
        dailyReplacements(db, tx, client, { ...day, scheduled_date: date }));
      assert.deepEqual(await read(), []);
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
    } finally {
      await deleteApp(app);
    }
  });
