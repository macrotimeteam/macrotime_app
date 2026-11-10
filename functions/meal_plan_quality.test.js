"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createMealPlanPreview, validatePlan } = require("./meal_plan_preview");
const { calculatePlanTotals, evaluatePlanAgainstGoals, isCompleteDayRequest } = require("./meal_plan_quality");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
const goals = { calories: 2000, protein: 150, carbs: 200, fat: 67 };
const low = { calories: 1500, protein: 110, carbs: 140, fat: 45 };

// Synthetic estimates exercise the contract; changed totals also change actual
// portions/ingredient quantities. These are not a nutrition lookup/database.
function plan(totals = goals, dates = ["2026-11-10"]) {
  return { schemaVersion: 1, meals: dates.flatMap(date => fixture.meals.map(meal => {
    const factor = totals.calories / 1900;
    return { ...structuredClone(meal), date, serving: `${factor.toFixed(3)} bowls`,
      ingredients: meal.ingredients.map(item => ({ ...item, amount: item.amount * factor })),
      nutrition: Object.fromEntries(Object.entries(totals).map(([key, value]) => [key, value / 4])) };
  })) };
}
function request(message = "Plan my meals today", overrides = {}) {
  return { auth: { uid: "owner" }, data: { schemaVersion: 1, message,
    currentDate: "2026-11-10", goals, ...overrides } };
}
function api(results, { now = () => 0, onCall } = {}) {
  const calls = [], quotas = [];
  const handler = createMealPlanPreview({ HttpsError, now,
    requireAuth: req => { if (!req.auth) throw new HttpsError("unauthenticated", "Sign in"); return req.auth.uid; },
    enforceRateLimit: async (...args) => quotas.push(args), parseJsonObject: JSON.parse,
    callGemini: async options => {
      calls.push(options);
      onCall?.(calls.length);
      const value = results[Math.min(calls.length - 1, results.length - 1)];
      if (value instanceof Error) throw value;
      return typeof value === "string" ? value : JSON.stringify(value);
    } });
  return { handler, calls, quotas };
}
function context(call) { return JSON.parse(call.parts[0].text); }

test("daily totals use validated meals, ignore forged totals and keep dates separate", () => {
  const raw = plan(goals, ["2026-11-10", "2026-11-11"]);
  raw.totals = { calories: 1 };
  const valid = validatePlan(raw);
  assert.deepEqual(calculatePlanTotals(valid, "2026-11-10"), [
    { date: "2026-11-10", totals: goals }, { date: "2026-11-11", totals: goals },
  ]);
  valid.meals.forEach(meal => { meal.date = null; });
  assert.deepEqual(calculatePlanTotals(valid, "2026-11-10"), [{ date: "2026-11-10",
    totals: { calories: 4000, protein: 300, carbs: 400, fat: 134 } }]);
});
for (const message of ["Plan my meals today", "Plan breakfast lunch and dinner",
  "Give me meals for the entire day", "Make a full-day meal plan", "Plan meals for two days",
  "Plan my meals today without breakfast", "Make a daily meal plan with vegetarian dinners",
  "Plan my meals today. Plan freely."]) {
  test(`full-day scope comes from the request: ${message}`, () => assert.equal(isCompleteDayRequest(message), true));
}
for (const message of ["Give me a lunch", "Make me breakfast", "Plan breakfast and lunch tomorrow",
  "Plan two meals", "Give me three snacks", "Make a dinner meal plan"]) {
  test(`partial-day scope: ${message}`, async () => {
    assert.equal(isCompleteDayRequest(message), false);
    const partial = plan(low); partial.meals = partial.meals.slice(0, 1);
    const backend = api([partial]);
    assert.deepEqual(await backend.handler(request(message)), partial);
    assert.equal(backend.calls.length, 1);
    assert.equal(context(backend.calls[0]).completeDay, false);
    assert.equal(context(backend.calls[0]).correction, undefined);
  });
}
test("a good non-exact plan returns immediately with no additional provider calls", async () => {
  const near = plan({ calories: 1990, protein: 151, carbs: 197, fat: 66 });
  const backend = api([near]);
  assert.deepEqual(await backend.handler(request()), near);
  assert.equal(backend.calls.length, 1);
  assert.deepEqual(backend.quotas, [["owner", "ai"]]);
});
for (const [key, min, max, below, above] of [
  ["calories",1960,2040,1959,2041], ["calories",1960,2040,1959.9999999,2040.0000001], ["protein",147,153,146.99,153.01],
  ["carbs",196,204,195.99,204.01], ["fat",65.66,68.34,65.6599,68.3401],
]) for (const [value, accepted] of [[min,true],[max,true],[below,false],[above,false]]) {
  test(`98–102% numeric boundary ${key}/${value}: ${accepted}`, () => {
    assert.equal(evaluatePlanAgainstGoals(validatePlan(plan({...goals,[key]:value})), goals).withinTolerance, accepted);
  });
}
test("all four acceptance ratios are exactly .98–1.02; no wide fallback exists", () => {
  const quality = require("./meal_plan_quality");
  assert.deepEqual(quality.preferred, Object.fromEntries(Object.keys(goals).map(key => [key,[.98,1.02]])));
  assert.equal(quality.fallback, undefined);
});
test("physical 1630/114/158/53 deficit is measured exactly before correction", async () => {
  const poor = {calories:1630,protein:114,carbs:158,fat:53};
  const backend = api([plan(poor), plan()]);
  await backend.handler(request());
  assert.deepEqual(context(backend.calls[1]).correction.dailyEvaluation[0].deficits,
    {calories:370,protein:36,carbs:42,fat:14});
});
test("one outside-target date fails even when the other date is balanced", async () => {
  const mixed = plan(goals, ["2026-11-10","2026-11-11"]);
  mixed.meals.slice(4).forEach(meal => { meal.nutrition.calories = 490 - .25; });
  const backend = api([mixed]);
  await assert.rejects(backend.handler(request("Plan meals for two days")), {code:"failed-precondition"});
  assert.equal(backend.calls.length,4);
});
test("underfilled day is corrected with exact measured deficits, foods and original goals", async () => {
  const original = plan(low), corrected = plan(), before = structuredClone(original);
  const backend = api([original, corrected]);
  assert.deepEqual(await backend.handler(request()), corrected);
  assert.equal(backend.calls.length, 2);
  const correction = context(backend.calls[1]);
  assert.deepEqual(correction.goals, goals);
  assert.deepEqual(correction.correction.previousPlan, original);
  assert.deepEqual(correction.correction.dailyEvaluation[0], {
    date: "2026-11-10", totals: low,
    differences: { calories: 500, protein: 40, carbs: 60, fat: 22 },
    deficits: { calories: 500, protein: 40, carbs: 60, fat: 22 },
    excesses: { calories: 0, protein: 0, carbs: 0, fat: 0 },
    withinTolerance: false,
  });
  assert.notDeepEqual(corrected.meals[0].ingredients, original.meals[0].ingredients);
  assert.deepEqual(original, before);
  assert.match(backend.calls[1].systemInstruction, /update serving, ingredients, instructions AND nutrition consistently/);
  assert.match(backend.calls[1].systemInstruction, /three main meals plus zero to two snacks/);
});
test("overfilled day is corrected with exact excesses and signed differences", async () => {
  const high = { calories: 2500, protein: 200, carbs: 250, fat: 90 };
  const backend = api([plan(high), plan()]);
  await backend.handler(request());
  assert.equal(backend.calls.length, 2);
  const report = context(backend.calls[1]).correction.dailyEvaluation[0];
  assert.deepEqual(report.deficits, { calories: 0, protein: 0, carbs: 0, fat: 0 });
  assert.deepEqual(report.excesses, { calories: 500, protein: 50, carbs: 50, fat: 23 });
  assert.deepEqual(report.differences, { calories: -500, protein: -50, carbs: -50, fat: -23 });
});
test("four total calls maximum; one final targeted correction can succeed", async () => {
  const backend = api([plan(low), plan({ ...low, calories: 1750 }), plan({ ...goals, calories: 1959 }), plan()]);
  assert.deepEqual(await backend.handler(request()), plan());
  assert.equal(backend.calls.length, 4);
  assert.equal(context(backend.calls[3]).correction.attempt, 4);
});
test("best outside-target candidate never becomes a successful fallback", async () => {
  const best = plan({ calories: 1850, protein: 140, carbs: 185, fat: 63 });
  const backend = api([plan(low), best, plan({ ...low, calories: 1750 })]);
  await assert.rejects(backend.handler(request()), {code:"failed-precondition"});
  assert.equal(backend.calls.length, 4);
});
for (const totals of [low, {calories:1630,protein:114,carbs:158,fat:53}, { ...goals, calories: 1699 }, { ...goals, calories: 2301 },
  { ...goals, protein: 119 }, { ...goals, carbs: 159 }, { ...goals, fat: 80.5 },
  { ...goals, protein: 188 }]) {
  test(`unacceptable full-day fallback fails honestly: ${JSON.stringify(totals)}`, async () => {
    const backend = api([plan(totals)]);
    await assert.rejects(backend.handler(request()), error => error.code === "failed-precondition" &&
      error.details.reason === "macro-targets-not-met");
    assert.equal(backend.calls.length, 4);
  });
}
test("former fallback boundaries are now rejected", () => {
  const edge = { calories: 1700, protein: 120, carbs: 160, fat: 53.6 };
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan(edge)), goals).withinTolerance, false);
  const upper = { calories: 2300, protein: 187.5, carbs: 240, fat: 80.4 };
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan(upper)), goals).withinTolerance, false);
});
test("one or two returned meals cannot bypass a full-day goal check", async () => {
  const incomplete = plan(); incomplete.meals = incomplete.meals.slice(0, 2);
  const backend = api([incomplete]);
  await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
  assert.equal(backend.calls.length, 4);
});
test("multi-day generation checks each date; combined totals cannot hide a deficient day", async () => {
  const half = plan({ calories: 1000, protein: 75, carbs: 100, fat: 33.5 }, ["2026-11-10", "2026-11-11"]);
  const full = plan(goals, ["2026-11-10", "2026-11-11"]);
  const backend = api([half, full]);
  assert.deepEqual(await backend.handler(request("Plan meals for two days")), full);
  const report = context(backend.calls[1]).correction.dailyEvaluation;
  assert.equal(report.length, 2);
  assert.deepEqual(report.map(day => day.totals.calories), [1000, 1000]);
});
test("correction cannot drop a failing date or only relabel macros without food changes", async () => {
  const initial = plan(low, ["2026-11-10", "2026-11-11"]);
  const relabeled = structuredClone(initial);
  relabeled.meals.forEach(meal => { meal.nutrition = { calories: 500, protein: 37.5, carbs: 50, fat: 16.75 }; });
  const backend = api([initial, plan(), relabeled]);
  await assert.rejects(backend.handler(request("Plan meals for two days")), { code: "failed-precondition" });
  assert.equal(backend.calls.length, 4);
});
test("malformed corrections cannot turn an outside-target candidate into success", async () => {
  const best = plan({ ...goals, calories: 1850 });
  const backend = api([best, "broken JSON", { schemaVersion: 1, meals: [] }]);
  await assert.rejects(backend.handler(request()), {code:"failed-precondition"});
  assert.equal(backend.calls.length, 4);
});
test("changing one portion does not permit inventing macros for other unchanged meals", async () => {
  const original = plan(low), cheated = structuredClone(original);
  cheated.meals.forEach(meal => { meal.nutrition = { calories: 500, protein: 37.5, carbs: 50, fat: 16.75 }; });
  cheated.meals[0].ingredients[0].amount += 10;
  const backend = api([original, cheated, cheated]);
  await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
  assert.equal(backend.calls.length, 4);
});
test("corrections share the 35-second budget instead of restarting a provider timeout", async () => {
  let clock = 0;
  const backend = api([plan(low), plan()], { now: () => clock,
    onCall: number => { clock += number === 1 ? 12000 : 10000; } });
  await backend.handler(request());
  assert.deepEqual(backend.calls.map(call => call.timeoutMs), [35000, 23000]);
});
test("budget exhaustion never returns an outside-target plan", async () => {
  for (const totals of [{ ...goals, calories: 1850 }, low]) {
    let clock = 0;
    const backend = api([plan(totals)], { now: () => clock, onCall: () => { clock = 35000; } });
    await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
    assert.equal(backend.calls.length, 1);
  }
});
test("correction timeout fails honestly; access/quota errors remain permanent", async () => {
  const near = plan({ ...goals, calories: 1850 });
  const backend = api([near, new HttpsError("deadline-exceeded", "Timeout")]);
  await assert.rejects(backend.handler(request()), {code:"failed-precondition"});
  for (const code of ["unauthenticated", "resource-exhausted", "failed-precondition"]) {
    const blocked = api([near, new HttpsError(code, "Blocked")]);
    await assert.rejects(blocked.handler(request()), { code });
    assert.equal(blocked.calls.length, 2);
  }
});
for (const [message, overrides] of [["Use Kitchen Only", {}], ["Plan my meals using only my kitchen", {}],
  ["Plan my meals today", { planningMode: "kitchenOnly", kitchen: { invented: "ignored" } }]]) {
  test(`empty Kitchen stops before quota or generation: ${message}/${JSON.stringify(overrides)}`, async () => {
    const backend = api([plan()]);
    await assert.rejects(backend.handler(request(message, overrides)), error =>
      error.code === "failed-precondition" && error.details.reason === "kitchen-empty" && /Plan Freely/.test(error.message));
    assert.deepEqual(backend.calls, []);
    assert.deepEqual(backend.quotas, []);
  });
}
test("free planning may add reasonable foods/portions while keeping truthful meal data", async () => {
  const full = plan();
  full.meals[2].ingredients.push({ name: "Banana", amount: 100, unit: "g" });
  const backend = api([plan(low), full]);
  const result = await backend.handler(request("Plan my meals today. Plan freely.", { planningMode: "free" }));
  assert.deepEqual(result.meals[2].ingredients.at(-1), { name: "Banana", amount: 100, unit: "g" });
  assert.deepEqual(calculatePlanTotals(result, "2026-11-10")[0].totals, goals);
  assert.match(backend.calls[1].systemInstruction, /reasonable foods, snacks or sides/);
});
test("future injected goals drive all checks and corrections instead of fixed development numbers", async () => {
  const injected = { calories: 2400, protein: 180, carbs: 250, fat: 75 };
  const backend = api([plan(), plan(injected)]);
  assert.deepEqual(await backend.handler(request("Plan my meals today", { goals: injected })), plan(injected));
  assert.deepEqual(context(backend.calls[1]).goals, injected);
});
