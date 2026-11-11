"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createMealPlanAdjust, selectTargets } = require("./meal_plan_adjust");
const { resolveSchedule, validateTimeUpdates } = require("./meal_plan_schedule");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
function plan(species = "cod") {
  const raw = structuredClone(fixture);
  raw.meals.forEach((meal, i) => { meal.id = `current-${i}`; });
  raw.meals[3].name = `Baked ${species} with Quinoa and Asparagus`;
  raw.meals[3].ingredients[0].name = species;
  raw.meals[3].time = "19:00";
  return raw;
}
function replacement(current, ids = ["current-3"]) {
  return { schemaVersion: 1, replacements: ids.map(id => {
    const meal = structuredClone(current.meals.find(item => item.id === id));
    delete meal.id;
    meal.name = "Roasted chicken with quinoa";
    meal.ingredients[0].name = "chicken";
    meal.instructions = ["Roast the chicken thoroughly and serve with quinoa."];
    return { mealId: id, meal };
  }) };
}
const selection = ids => ({ schemaVersion: 1, targetMealIds: ids });
function request(message = "I don't like fish", current = plan()) {
  return { auth: { uid: "owner" }, data: { schemaVersion: 1, message, currentPlan: current } };
}
function backend(responses = [], { limited = false, now = () => 0, onCall } = {}) {
  const calls = [], quotas = [];
  const handler = createMealPlanAdjust({ HttpsError, now,
    requireAuth: req => { if (!req.auth) throw new HttpsError("unauthenticated", "Sign in"); return req.auth.uid; },
    enforceRateLimit: async (...args) => { quotas.push(args); if (limited) throw new HttpsError("resource-exhausted", "Quota"); },
    parseJsonObject: JSON.parse,
    callGemini: async options => {
      calls.push(options); onCall?.(calls.length);
      const value = responses[calls.length - 1] ?? (Object.hasOwn(responses.at(-1) || {}, "replacements") ? selection([]) : undefined);
      if (value instanceof Error) throw value;
      return typeof value === "string" ? value : JSON.stringify(value);
    } });
  return { handler, calls, quotas };
}
const sent = options => JSON.parse(options.parts[0].text);
for (const species of ["cod", "salmon", "tuna"]) {
  test(`fish exclusion can select ${species} by existing ID, then replace only dinner`, async () => {
    const current = plan(species), input = request("I don't like fish", current), before = structuredClone(input);
    assert.deepEqual(selectTargets(input.data.message, current.meals), []);
    const api = backend([selection(["current-3"]), replacement(current)]);
    const result = await api.handler(input);
    assert.deepEqual(result, { ...replacement(current), targetMealIds: ["current-3"] });
    assert.equal(api.calls.length, 3);
    assert.deepEqual(api.quotas, [["owner", "ai"]]);
    const select = sent(api.calls[0]);
    assert.equal(select.message, "I don't like fish");
    assert.deepEqual(select.meals, current.meals.map(meal => ({ id: meal.id, name: meal.name,
      ingredients: meal.ingredients.map(item => item.name) })));
    assert.doesNotMatch(JSON.stringify(select), /nutrition|instructions|profile|kitchen|serving/i);
    assert.match(api.calls[0].systemInstruction, /fish can include cod, salmon or tuna/);
    const generate = sent(api.calls[1]);
    assert.deepEqual(generate.targetMeals.map(meal => meal.id), ["current-3"]);
    assert.deepEqual(generate.fixedMeals, current.meals.slice(0, 3));
    assert.deepEqual(generate.replacementMacroBudgets, [{ mealId: "current-3", calories: 520, protein: 48, carbs: 42, fat: 18 }]);
    assert.match(api.calls[1].systemInstruction, /ENTIRE disliked category/);
    assert.doesNotMatch(JSON.stringify(result.replacements[0].meal), /cod|salmon|tuna|fish/i);
    assert.deepEqual(input, before);
  });
}
test("semantic selection can identify multiple fish meals without touching other IDs", async () => {
  const current = plan();
  current.meals[1].ingredients[0].name = "tuna";
  const api = backend([selection(["current-1", "current-3"]), replacement(current, ["current-1", "current-3"])]);
  const result = await api.handler(request("I don't like fish", current));
  assert.deepEqual(result.targetMealIds, ["current-1", "current-3"]);
  assert.deepEqual(sent(api.calls[1]).fixedMeals.map(meal => meal.id), ["current-0", "current-2"]);
});
for (const species of ["salmon","cod","tuna","tilapia","shrimp"]) {
  test(`semantic replacement is rejected when exclusion verification still finds ${species}`, async () => {
    const current = plan(), bad = replacement(current);
    bad.replacements[0].meal.name = `Baked ${species}`;
    bad.replacements[0].meal.ingredients[0].name = species;
    const before = structuredClone(current);
    const api = backend([selection(["current-3"]), bad, selection(["current-3"])]);
    await assert.rejects(api.handler(request("I don't like fish",current)), error =>
      error.code === "failed-precondition" && error.details.reason === "category-exclusion-not-met");
    assert.equal(api.calls.length,3);
    assert.deepEqual(sent(api.calls[2]).meals[0].ingredients[0],species);
    assert.deepEqual(current,before);
  });
}
test("more protein at breakfast targets only the existing breakfast", async () => {
  const current = plan(), api = backend([replacement(current,["current-0"])]);
  await api.handler(request("More protein at breakfast",current));
  assert.deepEqual(sent(api.calls[0]).targetMeals.map(meal=>meal.id),["current-0"]);
  assert.equal(api.calls.length,1);
});
for (const message of ["Avoid seafood", "I don't like red meat", "Remove dairy", "I don't want nuts"]) {
  test(`category language uses the constrained selector: ${message}`, async () => {
    const api = backend([selection([])]);
    assert.deepEqual(await api.handler(request(message)), { schemaVersion: 1, needsClarification: true });
    assert.equal(api.calls.length, 1);
  });
}
for (const message of ["I don't like salmon", "Replace the cod", "Change dinner", "Remove yogurt"]) {
  test(`direct match stays on the one-call fast path: ${message}`, async () => {
    const current = plan(message.includes("salmon") ? "salmon" : "cod");
    const targets = selectTargets(message, current.meals).map(meal => meal.id);
    const api = backend([replacement(current, targets)]);
    const result = await api.handler(request(message, current));
    assert.equal(api.calls.length, 1);
    assert.equal(Object.hasOwn(result, "targetMealIds"), false);
    assert.equal(sent(api.calls[0]).targetMeals.length, 1);
  });
}
for (const message of ["I don't like that", "Avoid those meals", "What fish is high in protein?", "I don't like fish, plan my meals today"]) {
  test(`ambiguous references/questions never invoke semantic selection: ${message}`, async () => {
    const api = backend();
    await assert.rejects(api.handler(request(message)), { code: "invalid-argument" });
    assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, []);
  });
}
const invalidSelections = [
  { schemaVersion: 2, targetMealIds: ["current-3"] },
  selection(["invented"]), selection(["old-plan-3"]), selection(["current-3", "current-3"]),
  selection(["current-0", "current-1", "current-2", "current-3", "extra"]),
  selection([true]), selection([null]), selection([" current-3 "]), selection("current-3"),
  { ...selection(["current-3"]), meals: [] }, { ...selection(["current-3"]), replacements: [] },
  { ...selection(["current-3"]), timeUpdates: [] }, "broken JSON", "x".repeat(16001),
];
for (const [index, invalid] of invalidSelections.entries()) {
  test(`invalid/mixed semantic selection is rejected before any replacement: ${index}`, async () => {
    const api = backend([invalid]);
    await assert.rejects(api.handler(request()), error => error.code === "internal" && error.details.reason === "semantic-target-invalid");
    assert.equal(api.calls.length, 1);
  });
}
test("no confident match clarifies without guessing or generating replacements", async () => {
  const api = backend([selection([])]);
  assert.deepEqual(await api.handler(request()), { schemaVersion: 1, needsClarification: true });
  assert.equal(api.calls.length, 1);
});
test("selection cannot authorize an unrelated replacement or whole-plan generation", async () => {
  for (const result of [replacement(plan(), ["current-0"]), plan(),
    { ...replacement(plan()), targetMealIds: ["current-0"] }]) {
    const api = backend([selection(["current-3"]), result]);
    await assert.rejects(api.handler(request()), { code: "internal" });
    assert.equal(api.calls.length, 2);
  }
});
test("semantic selection requires auth and quota before either provider step", async () => {
  const api = backend(), input = request(); delete input.auth;
  await assert.rejects(api.handler(input), { code: "unauthenticated" });
  assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, []);
  const limited = backend([], { limited: true });
  await assert.rejects(limited.handler(request()), { code: "resource-exhausted" });
  assert.deepEqual(limited.calls, []);
});
test("provider failures keep transient/permanent codes and share one timeout budget", async () => {
  for (const code of ["unavailable", "permission-denied", "resource-exhausted"]) {
    for (const stage of [0, 1]) {
      const api = backend([...(stage ? [selection(["current-3"])] : []), new HttpsError(code, "Safe failure")]);
      await assert.rejects(api.handler(request()), { code });
      assert.equal(api.calls.length, stage + 1);
    }
  }
  let clock = 0;
  const api = backend([selection(["current-3"]), replacement(plan())], {
    now: () => clock, onCall: () => { clock += 10000; },
  });
  await api.handler(request());
  assert.deepEqual(api.calls.map(call => call.timeoutMs), [35000, 25000, 15000]);
});
for (const [message, expected] of [
  ["I workout from 7 PM to 8 PM and get home around 8:30", { "current-2": "17:30", "current-3": "20:30" }],
  ["I have class from 6:30 PM to 8 PM", { "current-3": "20:00" }],
  ["I work from 4 PM to 9 PM and get home at 9:30", { "current-3": "21:30" }],
]) {
  test(`range patches only necessary times without provider or nutrition data: ${message}`, async () => {
    const api = backend(), input = request(message), before = structuredClone(input);
    input.data.kind = "schedule";
    before.data.kind = "schedule";
    assert.deepEqual(await api.handler(input), { schemaVersion: 1,
      timeUpdates: Object.entries(expected).map(([mealId, time]) => ({ mealId, time })) });
    assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, [["owner", "ai"]]);
    assert.deepEqual(input, before);
  });
}
test("already suitable pre-workout snack and unrelated breakfast/lunch stay untargeted", () => {
  const current = plan(); current.meals[2].time = "17:30";
  const resolved = resolveSchedule("I workout from 7 PM to 8 PM and get home around 8:30", current.meals, null, () => []);
  assert.deepEqual(resolved.targets.map(meal => meal.id), ["current-3"]);
  assert.throws(() => validateTimeUpdates({ schemaVersion: 1, timeUpdates: [{ mealId: "current-3", time: "19:30" }] }, resolved));
  assert.throws(() => validateTimeUpdates({ schemaVersion: 1, timeUpdates: [{ mealId: "current-3", time: "20:30", nutrition: {} }] }, resolved));
});
