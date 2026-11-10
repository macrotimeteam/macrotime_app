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
  const near = plan({ calories: 1990, protein: 155, carbs: 197, fat: 66 });
  const backend = api([near]);
  assert.deepEqual(await backend.handler(request()), near);
  assert.equal(backend.calls.length, 1);
  assert.deepEqual(backend.quotas, [["owner", "ai"]]);
});
test("preferred boundaries are inclusive, with a small protein excess allowed", () => {
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan({ calories: 1900, protein: 135, carbs: 180, fat: 60.3 })), goals).withinTolerance, true);
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan({ calories: 2100, protein: 172.5, carbs: 220, fat: 73.7 })), goals).withinTolerance, true);
  for (const [key, value] of [["calories", 1899], ["protein", 134.9], ["protein", 172.6], ["carbs", 179], ["fat", 73.8]]) {
    assert.equal(evaluatePlanAgainstGoals(validatePlan(plan({ ...goals, [key]: value })), goals).withinTolerance, false);
  }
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
    withinTolerance: false, fallbackAllowed: false,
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
test("three total calls maximum; one final targeted correction can succeed", async () => {
  const backend = api([plan(low), plan({ ...low, calories: 1750 }), plan()]);
  assert.deepEqual(await backend.handler(request()), plan());
  assert.equal(backend.calls.length, 3);
  assert.equal(context(backend.calls[2]).correction.attempt, 3);
});
test("best reasonable fallback wins even when the final attempt is worse", async () => {
  const best = plan({ calories: 1850, protein: 140, carbs: 185, fat: 63 });
  const backend = api([plan(low), best, plan({ ...low, calories: 1750 })]);
  assert.deepEqual(await backend.handler(request()), best);
  assert.equal(backend.calls.length, 3);
});
for (const totals of [low, { ...goals, calories: 1699 }, { ...goals, calories: 2301 },
  { ...goals, protein: 119 }, { ...goals, carbs: 159 }, { ...goals, fat: 80.5 },
  { ...goals, protein: 188 }]) {
  test(`unacceptable full-day fallback fails honestly: ${JSON.stringify(totals)}`, async () => {
    const backend = api([plan(totals)]);
    await assert.rejects(backend.handler(request()), error => error.code === "failed-precondition" &&
      error.details.reason === "macro-targets-not-met");
    assert.equal(backend.calls.length, 3);
  });
}
test("fallback boundary requires every macro and every date to remain bounded", () => {
  const edge = { calories: 1700, protein: 120, carbs: 160, fat: 53.6 };
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan(edge)), goals).fallbackAllowed, true);
  const upper = { calories: 2300, protein: 187.5, carbs: 240, fat: 80.4 };
  assert.equal(evaluatePlanAgainstGoals(validatePlan(plan(upper)), goals).fallbackAllowed, true);
});
test("one or two returned meals cannot bypass a full-day goal check", async () => {
  const incomplete = plan(); incomplete.meals = incomplete.meals.slice(0, 2);
  const backend = api([incomplete]);
  await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
  assert.equal(backend.calls.length, 3);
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
  assert.equal(backend.calls.length, 3);
});
test("malformed corrections cannot supersede a valid fallback or weaken schema checks", async () => {
  const best = plan({ ...goals, calories: 1850 });
  const backend = api([best, "broken JSON", { schemaVersion: 1, meals: [] }]);
  assert.deepEqual(await backend.handler(request()), best);
  assert.equal(backend.calls.length, 3);
});
test("changing one portion does not permit inventing macros for other unchanged meals", async () => {
  const original = plan(low), cheated = structuredClone(original);
  cheated.meals.forEach(meal => { meal.nutrition = { calories: 500, protein: 37.5, carbs: 50, fat: 16.75 }; });
  cheated.meals[0].ingredients[0].amount += 10;
  const backend = api([original, cheated, cheated]);
  await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
  assert.equal(backend.calls.length, 3);
});
test("corrections share the 35-second budget instead of restarting a provider timeout", async () => {
  let clock = 0;
  const backend = api([plan(low), plan()], { now: () => clock,
    onCall: number => { clock += number === 1 ? 12000 : 10000; } });
  await backend.handler(request());
  assert.deepEqual(backend.calls.map(call => call.timeoutMs), [35000, 23000]);
});
test("budget exhaustion keeps only a reasonable fallback and never starts another call", async () => {
  for (const [totals, accepted] of [[{ ...goals, calories: 1850 }, true], [low, false]]) {
    let clock = 0;
    const backend = api([plan(totals)], { now: () => clock, onCall: () => { clock = 35000; } });
    if (accepted) assert.deepEqual(await backend.handler(request()), plan(totals));
    else await assert.rejects(backend.handler(request()), { code: "failed-precondition" });
    assert.equal(backend.calls.length, 1);
  }
});
test("correction timeout retains a reasonable fallback; access/quota errors remain permanent", async () => {
  const near = plan({ ...goals, calories: 1850 });
  const backend = api([near, new HttpsError("deadline-exceeded", "Timeout")]);
  assert.deepEqual(await backend.handler(request()), near);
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
