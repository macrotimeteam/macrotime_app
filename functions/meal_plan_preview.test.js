"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { validatePlan, createMealPlanPreview } = require("./meal_plan_preview");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_preview.json");
const copy = () => structuredClone(fixture);

test("version 1 contract preserves exact dates, ordered recipes and unknown nutrition", () => {
  const plan = validatePlan(copy());
  assert.equal(plan.meals.length, 2);
  assert.equal(plan.meals[0].date, "2026-11-10");
  assert.equal(plan.meals[0].time, "08:00");
  assert.equal(plan.meals[0].ingredients[0].amount, 200);
  assert.equal(plan.meals[0].instructions[1], "Top with blueberries and serve.");
  assert.equal(plan.meals[0].nutrition.fiber, 7);
  assert.equal(plan.meals[1].nutrition.fiber, undefined);
  const raw = copy();
  raw.meals[0].nutrition.fiber = null;
  raw.meals[0].nutrition.sodium = 0;
  raw.meals[0].owner = "not-an-app-owner-field";
  assert.equal(validatePlan(raw).meals[0].nutrition.sodium, 0);
  assert.equal(validatePlan(raw).meals[0].nutrition.fiber, undefined);
  assert.equal(validatePlan(raw).meals[0].owner, undefined);
});

for (const key of ["calories", "protein", "carbs", "fat"]) {
  test(`required macro ${key} rejects absent, coerced, nonfinite or negative values`, () => {
    for (const value of [undefined, null, "30", true, -1, Infinity, NaN, 100001]) {
      const raw = copy(); raw.meals[0].nutrition[key] = value;
      assert.throws(() => validatePlan(raw));
    }
  });
}
test("optional nutrients also reject malformed or unknown fields", () => {
  for (const value of ["30", true, -1, Infinity, NaN, 100001]) {
    const raw = copy(); raw.meals[0].nutrition.fiber = value;
    assert.throws(() => validatePlan(raw));
  }
  const raw = copy(); raw.meals[0].nutrition.unknown = 12;
  assert.throws(() => validatePlan(raw));
});
const mutations = {
  "empty meal list": (r) => { r.meals = []; },
  "too many meals": (r) => { r.meals = Array(13).fill(r.meals[0]); },
  "invalid version": (r) => { r.schemaVersion = 2; },
  "invalid meal": (r) => { r.meals[0] = null; },
  "blank name": (r) => { r.meals[0].name = " "; },
  "long name": (r) => { r.meals[0].name = "x".repeat(161); },
  "invalid slot": (r) => { r.meals[0].slot = "delete"; },
  "invalid calendar date": (r) => { r.meals[0].date = "2026-02-30"; },
  "invalid year": (r) => { r.meals[0].date = "1999-01-01"; },
  "invalid time": (r) => { r.meals[0].time = "24:00"; },
  "blank serving": (r) => { r.meals[0].serving = ""; },
  "empty ingredients": (r) => { r.meals[0].ingredients = []; },
  "too many ingredients": (r) => { r.meals[0].ingredients = Array(33).fill(r.meals[0].ingredients[0]); },
  "invalid ingredient": (r) => { r.meals[0].ingredients[0] = null; },
  "zero amount": (r) => { r.meals[0].ingredients[0].amount = 0; },
  "negative amount": (r) => { r.meals[0].ingredients[0].amount = -1; },
  "nonfinite amount": (r) => { r.meals[0].ingredients[0].amount = Infinity; },
  "coerced amount": (r) => { r.meals[0].ingredients[0].amount = "200"; },
  "blank ingredient": (r) => { r.meals[0].ingredients[0].name = ""; },
  "blank unit": (r) => { r.meals[0].ingredients[0].unit = ""; },
  "long preparation": (r) => { r.meals[0].ingredients[0].preparation = "x".repeat(121); },
  "prose instructions": (r) => { r.meals[0].instructions = "unstructured prose"; },
  "empty instructions": (r) => { r.meals[0].instructions = []; },
  "too many steps": (r) => { r.meals[0].instructions = Array(21).fill("Step"); },
  "long step": (r) => { r.meals[0].instructions = ["x".repeat(1001)]; },
  "blank step": (r) => { r.meals[0].instructions = [" "]; },
  "wrong step type": (r) => { r.meals[0].instructions = [1]; },
  "oversized body": (r) => { r.extra = "x".repeat(128001); },
};
for (const [label, mutate] of Object.entries(mutations)) {
  test(`meal preview rejects ${label}`, () => {
    const raw = copy(); mutate(raw); assert.throws(() => validatePlan(raw));
  });
}
test("maximum counts, null dates and absent times are supported", () => {
  const raw = copy(), meal = raw.meals[0];
  delete meal.date; meal.time = null;
  meal.ingredients = Array(32).fill(meal.ingredients[0]);
  meal.instructions = Array(20).fill("Step");
  raw.meals = Array(12).fill(meal);
  const result = validatePlan(raw);
  assert.equal(result.meals.length, 12);
  assert.equal(result.meals[0].date, null);
  assert.equal(result.meals[0].time, null);
});

function api({ limited = false, result = JSON.stringify(fixture), failure } = {}) {
  const calls = [], quotas = [];
  const handler = createMealPlanPreview({
    HttpsError,
    requireAuth: (request) => {
      if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Sign in");
      return request.auth.uid;
    },
    enforceRateLimit: async (uid, bucket) => {
      quotas.push({ uid, bucket });
      if (limited) throw new HttpsError("resource-exhausted", "Limit reached");
    },
    callGemini: async (options) => { calls.push(options); if (failure) throw failure; return result; },
    parseJsonObject: JSON.parse,
  });
  return { handler, calls, quotas };
}
const request = () => ({ auth: { uid: "owner" }, data: {
  schemaVersion: 1, message: "Plan breakfast and lunch tomorrow", currentDate: "2026-12-31",
  goals: {calories:2000,protein:150,carbs:200,fat:67},
} });
test("auth and typed request validation happen before quota or provider work", async () => {
  const backend = api();
  await assert.rejects(backend.handler({ data: request().data }), { code: "unauthenticated" });
  for (const data of [null, {}, { ...request().data, message: "" },
    { ...request().data, message: "x".repeat(4001) },
    { ...request().data, currentDate: "2026-02-30" },
    { ...request().data, schemaVersion: 2 }]) {
    await assert.rejects(backend.handler({ auth: { uid: "owner" }, data }), { code: "invalid-argument" });
  }
  assert.equal(backend.calls.length, 0);
  assert.equal(backend.quotas.length, 0);
});
test("quota enforced before generation; provider errors retain safe types", async () => {
  const limited = api({ limited: true });
  await assert.rejects(limited.handler(request()), { code: "resource-exhausted" });
  assert.equal(limited.calls.length, 0);
  const failed = api({ failure: new HttpsError("unavailable", "Try again") });
  await assert.rejects(failed.handler(request()), { code: "unavailable" });
});
test("structured provider gets JSON mode, exact date anchor and no cross-feature context", async () => {
  const backend = api(), req = request();
  req.data.kitchen = { secretInventory: "ignored" };
  req.data.profile = { calories: 9000 };
  const plan = await backend.handler(req);
  assert.equal(plan.meals.length, 2);
  assert.deepEqual(backend.quotas, [{ uid: "owner", bucket: "ai" }]);
  assert.equal(backend.calls[0].jsonResponse, true);
  assert.match(backend.calls[0].systemInstruction, /preview/i);
  assert.deepEqual(JSON.parse(backend.calls[0].parts[0].text), {
    message: "Plan breakfast and lunch tomorrow", currentDate: "2026-12-31",
    goals: req.data.goals, completeDay: false,
  });
  assert.doesNotMatch(JSON.stringify(backend.calls), /secretInventory|9000/);
});
test("malformed, oversized and incomplete provider replies never become partial plans", async () => {
  for (const result of ["broken JSON", "x".repeat(128001), JSON.stringify({ schemaVersion: 1, meals: [] })]) {
    await assert.rejects(api({ result }).handler(request()), (error) =>
      error.code === "internal" && error.details.reason === "unreadable-response");
  }
});
