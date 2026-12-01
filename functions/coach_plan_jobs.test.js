"use strict";

const assert = require("node:assert/strict");
const test = require("node:test");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");
const { createCoachPlanJobs } = require("./coach_plan_jobs");

const goals = { calories: 2200, protein: 150, carbs: 220, fat: 80 };
const data = { schemaVersion: 1, requestId: "plan-1", message: "Plan my meals today",
  currentDate: "2026-11-30", planningMode: "free", fallbackGoals: goals, localMeals: [] };

function jobHarness(generate) {
  const documents = new Map(), notifications = [];
  const reference = path => ({ path, collection: name => reference(path + "/" + name),
    doc: id => reference(path ? path + "/" + id : id) });
  let transactions = Promise.resolve();
  const db = { collection: name => reference(name),
    runTransaction(callback) {
      const pending = transactions.then(async () => {
        const next = new Map(documents);
        const result = await callback({
          get: async ref => ({ data: () => structuredClone(next.get(ref.path)) }),
          set: (ref, value) => next.set(ref.path, value),
          create: (ref, value) => {
            assert.ok(!next.has(ref.path), "cannot queue a duplicate job");
            next.set(ref.path, value);
          },
          update: (ref, value) => {
            assert.ok(next.has(ref.path), "cannot update a missing job");
            next.set(ref.path, { ...next.get(ref.path), ...value });
          },
          delete: ref => next.delete(ref.path),
        });
        documents.clear();
        for (const entry of next.entries()) documents.set(...entry);
        return result;
      });
      transactions = pending.catch(() => {});
      return pending;
    } };
  const jobs = createCoachPlanJobs({ getFirestore: () => db, HttpsError, generate,
    requireAuth: request => {
      if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Sign in");
      return request.auth.uid;
    },
    sendNotification: async token => notifications.push(token),
  });
  const auth = { uid: "owner" };
  const event = { params: { uid: "owner", requestId: data.requestId } };
  const view = () => documents.get("users/owner/coach_planning/latest");
  const privateJob = () => documents.get("ai_usage/owner/coach_planning/latest");
  return { jobs, documents, notifications, auth, event, view, privateJob };
}

test("the callable acknowledges one durable job, which can finish after the client leaves", async () => {
  let runs = 0;
  const result = { kind: "complete", plan: { schemaVersion: 1, meals: [] } };
  const h = jobHarness(async request => {
    runs++;
    assert.equal(request.auth.uid, "owner");
    assert.deepEqual(request.data, data);
    return result;
  });
  const request = { auth: h.auth, data };
  await assert.rejects(h.jobs.start({ data }), { code: "unauthenticated" });
  assert.deepEqual(await Promise.all([h.jobs.start(request), h.jobs.start(request)]),
    [{ requestId: data.requestId }, { requestId: data.requestId }]);
  assert.equal(runs, 0);
  assert.equal(h.view().phase, "queued");
  assert.deepEqual(h.documents.get("ai_usage/owner/coach_plan_queue/plan-1"), {});
  await assert.rejects(h.jobs.start({ ...request, data: { ...data, requestId: "different" } }), { code: "already-exists" });

  const token = "example_device_token";
  assert.equal((await h.jobs.registerNotification({ auth: { uid: "other" }, data: { requestId: data.requestId, token } })).registered, false);
  await h.jobs.registerNotification({ auth: h.auth, data: { requestId: data.requestId, token } });
  await h.jobs.work(h.event);
  await h.jobs.work(h.event); // Eventarc can redeliver after completion.
  await h.jobs.registerNotification({ auth: h.auth, data: { requestId: data.requestId, token } });
  assert.equal(runs, 1);
  assert.equal(h.view().phase, "ready");
  assert.deepEqual(h.view().result, result);
  assert.deepEqual(h.notifications, [token]);
  assert.equal(h.privateJob().request, undefined);
  assert.equal(h.privateJob().token, null);
  await h.jobs.retire({ auth: h.auth, data: { requestId: data.requestId } });
  assert.equal(h.view(), undefined);
});

test("resetting Coach retires a queued plan and ignores a late worker event", async () => {
  const h = jobHarness(async () => assert.fail("a retired plan should not run"));
  const request = { auth: h.auth, data };
  await h.jobs.start(request);
  await h.jobs.retire({ auth: h.auth, data: { requestId: data.requestId } });
  await h.jobs.work(h.event);
  assert.equal(h.view(), undefined);
  assert.equal(h.privateJob().phase, "retired");
  assert.equal(h.documents.has("ai_usage/owner/coach_plan_queue/plan-1"), false);
});

test("a provider timeout queues a retry and completion can notify after a late opt-in", async () => {
  let attempts = 0;
  const h = jobHarness(async () => {
    if (++attempts === 1) throw new HttpsError("deadline-exceeded", "provider deadline");
    return { kind: "complete", plan: { schemaVersion: 1, meals: [] } };
  });
  await h.jobs.start({ auth: h.auth, data });
  await assert.rejects(h.jobs.work(h.event), /Retry meal plan generation/);
  assert.equal(h.view().phase, "queued");
  await h.jobs.work(h.event);
  assert.equal(h.view().phase, "ready");
  await h.jobs.registerNotification({ auth: h.auth, data: { requestId: data.requestId, token: "another_device_token" } });
  assert.deepEqual(h.notifications, ["another_device_token"]);
});

test("the worker returns a database-grounded plan without a final model round or Meal Log writes", async () => {
  const food = { fdcId: 101, name: "Rice, cooked", per100g: { calories: 130, protein: 3, carbs: 28, fat: 0.3 } };
  const call = (name, args) => ({ parts: [{ functionCall: { name, args } }] });
  let round = 0;
  const generate = createCoachActions({ backgroundPlanning: true, HttpsError,
    requireAuth: request => request.auth.uid, enforceRateLimit: async () => {},
    store: { cached: async () => null, context: async () => ({ goals, inventory: [] }),
      commit: async () => assert.fail("a draft cannot write to Meal Log") },
    foodDatabase: { search: async () => [food] },
    callGemini: async options => {
      assert.deepEqual(options.functionDeclarations.map(tool => tool.name), ["search_foods", "replace_plan"]);
      assert.ok(options.timeoutMs > 100000);
      if (++round === 1) throw new HttpsError("deadline-exceeded", "one provider round timed out");
      if (round === 2) return call("search_foods", { queries: ["Rice, cooked"] });
      assert.equal(round, 3);
      return call("replace_plan", { fullDay: false, meals: [{
        slot: "dinner", date: data.currentDate, time: "19:00", name: "Rice Bowl", serving: "1 bowl",
        ingredients: [{ fdcId: 101, grams: 150 }], instructions: ["Serve warm."],
      }] });
    },
  });
  const result = await generate({ auth: { uid: "owner" }, data: { ...data, message: "Plan dinner today" } });
  assert.equal(result.planChanged, true);
  assert.equal(result.plan.meals[0].nutrition.calories, 195);
  assert.equal(result.localChanges, undefined);
  assert.equal(result.receipts[0].tool, "replace_plan");
});

test("background adjustments notify only when they produce a plan and retain baselines for local changes", async () => {
  const ownedEntry = { id: "saved-lunch", name: "Rice", date: data.currentDate, slot: "lunch", time: "13:00",
    serving: "100 g", servings: 1, planned: true, nutrition: { calories: 130, protein: 2, carbs: 28, fat: 0 } };
  const version = "a".repeat(64);
  const { planningMode, ...base } = data;
  const request = { ...base, backgroundTurn: true, localMeals: [ownedEntry],
    localVersions: [{ id: ownedEntry.id, version }] };
  const result = { kind: "complete", plan: { schemaVersion: 1, meals: [] },
    localChanges: { upserts: [{ ...ownedEntry, time: "14:00" }], deletes: [] } };
  const h = jobHarness(async () => result);
  assert.deepEqual(await h.jobs.start({ auth: h.auth, data: request }), { requestId: data.requestId });
  assert.equal(h.view().mode, "turn");
  await h.jobs.registerNotification({ auth: h.auth, data: { requestId: data.requestId, token: "example_device_token" } });
  await h.jobs.work(h.event);
  assert.deepEqual(h.view().result, result);
  assert.deepEqual(h.view().expectedVersions, { [ownedEntry.id]: version });
  assert.deepEqual(h.notifications, ["example_device_token"]);

  const noPlan = jobHarness(async () => ({ kind: "complete", plan: null }));
  await noPlan.jobs.start({ auth: noPlan.auth, data: request });
  await noPlan.jobs.registerNotification({ auth: noPlan.auth, data: { requestId: data.requestId, token: "example_device_token" } });
  await noPlan.jobs.work(noPlan.event);
  assert.deepEqual(noPlan.notifications, []);
});
