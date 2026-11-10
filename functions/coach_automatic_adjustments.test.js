const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
// Synthetic database IDs with fixed per-100g fixtures; never live food lookups.
const foods = [
  [101, "Chicken, cooked", 165, 31, 0, 3.6], [102, "Brown rice, cooked", 123, 2.74, 25.58, .97],
  [103, "Broccoli, cooked", 35, 2.38, 7.18, .41], [104, "Salmon, cooked", 206, 22.1, 0, 12.35],
  [105, "Quinoa, cooked", 120, 4.4, 21.3, 1.92], [106, "Asparagus, cooked", 22, 2.4, 4.11, .22],
].map(([fdcId, name, calories, protein, carbs, fat]) => ({ fdcId, name, per100g: { calories, protein, carbs, fat } }));
const macroKeys = ["calories", "protein", "carbs", "fat"];
const sum = meals => Object.fromEntries(macroKeys.map(k => [k, meals.reduce((total, meal) => total + meal.nutrition[k], 0)]));
const nutrition = items => Object.fromEntries(macroKeys.map(k => [k, items.reduce((total, i) =>
  total + foods.find(f => f.fdcId === i.fdcId).per100g[k] * i.amount / 100, 0)]));
function currentPlan() {
  const meals = structuredClone(fixture.meals).map((meal, i) => ({ id: `meal-${i}`, ...meal }));
  const ingredient = (fdcId, amount) => ({ name: foods.find(f => f.fdcId === fdcId).name, fdcId, amount, unit: "g", preparation: "cooked" });
  meals[1].ingredients = [ingredient(101, 150), ingredient(102, 200), ingredient(103, 100)];
  meals[3].ingredients = [ingredient(104, 150), ingredient(105, 185), ingredient(106, 100)];
  meals[1].nutrition = nutrition(meals[1].ingredients);
  meals[3].nutrition = nutrition(meals[3].ingredients);
  return { schemaVersion: 1, meals };
}
const call = (name, args) => ({ parts: [{ functionCall: { name, args } }] });
const interpret = actions => call("interpret_request", { mode: "action", actions });
const carbIntent = (ids = ["meal-1", "meal-3"]) => ({ kind: "nutrition", mealIds: ids, nutrient: "carbs", direction: "decrease" });
const portions = (rice, quinoa) => call("adjust_ingredient_portions", { meals: [
  ...(rice == null ? [] : [{ mealId: "meal-1", portions: [{ ingredientIndex: 1, grams: rice }] }]),
  ...(quinoa == null ? [] : [{ mealId: "meal-3", portions: [{ ingredientIndex: 1, grams: quinoa }] }]),
] });
const done = (message = "Reduced the rice and quinoa portions. Your updated plan is ready.") => call("finish", { kind: "complete", message });
function harness(sequence, { databaseError = false } = {}) {
  const models = [], commits = [], details = [], searches = [];
  let index = 0;
  const handler = createCoachActions({ HttpsError,
    requireAuth: r => { if (!r.auth?.uid) throw new HttpsError("unauthenticated", "Sign in"); return r.auth.uid; },
    enforceRateLimit: async () => {},
    callGemini: async options => { models.push(structuredClone(options)); return sequence[index++] ?? done(); },
    foodDatabase: {
      get: async id => { details.push(id); if (databaseError) throw Error("private transport detail"); return foods.find(f => f.fdcId === id); },
      search: async query => { searches.push(query); return foods; },
    },
    store: { cached: async () => null,
      context: async () => ({ profile: null, goals: { calories: 2000, protein: 150, carbs: 200, fat: 67 }, inventory: [] }),
      commit: async (...args) => { commits.push(args); return args[4]; } },
  });
  const request = message => ({ auth: { uid: "owner" }, data: { schemaVersion: 1, requestId: "automatic-test",
    currentDate: "2026-11-10", fallbackGoals: { calories: 2000, protein: 150, carbs: 200, fat: 67 }, message,
    current: { versionId: "before", plan: currentPlan() }, history: [], recentPlans: [], focusMealIds: [] } });
  return { handler, request, models, commits, details, searches };
}
for (const message of ["My lunch break starts at 1:30 pm.", "I will actually eat lunch at 1:30 pm.",
  "My lunch break starts at 1:30.", "Move lunch to 1:30 PM"]) {
  test(`direct/implied lunch scheduling preserves all food and nutrition: ${message}`, async () => {
    const api = harness([interpret([{ kind: "schedule", mealIds: ["meal-1"], time: "13:30" }]),
      call("set_meal_times", { updates: [{ mealId: "meal-1", time: "13:30" }] }), done("Moved lunch to 1:30 PM.")]);
    const request = api.request(message), before = structuredClone(request);
    const result = await api.handler(request);
    assert.equal(result.plan.meals[1].time, "13:30");
    for (const [i, meal] of result.plan.meals.entries()) assert.deepEqual(meal,
      { ...before.data.current.plan.meals[i], ...(i === 1 ? { time: "13:30" } : {}) });
    assert.deepEqual(api.details, []); assert.deepEqual(api.searches, []); assert.deepEqual(request, before);
    assert.equal(api.models[0].contents[0].parts[0].text, message);
  });
}
for (const [message, rice, quinoa] of [
  ["I want less carbs.", 140, 110], ["I want fewer carbs.", 150, null],
  ["That's too many carbs.", null, 130], ["Make it a little lower in carbs.", 180, null],
  ["Can we lower my carbs a little?", 175, null], ["Make my meals less carb-heavy.", 160, 140],
]) test(`automatic meal/ingredient selection produces a real carb reduction: ${message}`, async () => {
  const ids = [...(rice == null ? [] : ["meal-1"]), ...(quinoa == null ? [] : ["meal-3"])];
  const api = harness([interpret([carbIntent(ids)]), portions(rice, quinoa), done()]);
  const request = api.request(message), before = structuredClone(request.data.current.plan);
  const result = await api.handler(request);
  const oldTotals = sum(before.meals), newTotals = sum(result.plan.meals);
  const delta = (rice == null ? 0 : (200 - rice) * 25.58 / 100) + (quinoa == null ? 0 : (185 - quinoa) * 21.3 / 100);
  assert.ok(Math.abs(oldTotals.carbs - newTotals.carbs - delta) < 1e-9);
  assert.ok(newTotals.carbs < oldTotals.carbs);
  assert.equal(result.kind, "complete"); assert.doesNotMatch(result.message, /\?/);
  for (const [i, meal] of result.plan.meals.entries()) {
    if (!ids.includes(meal.id)) { assert.deepEqual(meal, before.meals[i]); continue; }
    assert.deepEqual(meal.nutrition, nutrition(meal.ingredients));
    assert.deepEqual({ ...meal, ingredients: before.meals[i].ingredients, nutrition: before.meals[i].nutrition }, before.meals[i]);
    for (const index of [0, 2]) assert.deepEqual(meal.ingredients[index], before.meals[i].ingredients[index]);
    assert.equal(meal.ingredients[1].amount, i === 1 ? rice : quinoa);
  }
  assert.equal(api.commits.length, 1);
});
test("intentional carb reduction stays below 98% of the original goal without macro rebalancing", async () => {
  const api = harness([interpret([carbIntent()]), portions(100, 90), done()]);
  const result = await api.handler(api.request("I'd like a lower-carb plan"));
  assert.ok(sum(result.plan.meals).carbs < result.goals.carbs * .98);
  assert.deepEqual(result.goals, { calories: 2000, protein: 150, carbs: 200, fat: 67 });
});
test("an actionable interpretation cannot finish with a meal-selection question", async () => {
  const api = harness([interpret([carbIntent()]), call("finish", { kind: "clarification", message: "Which meal would you like to adjust?" }),
    portions(140, 110), done()]);
  const result = await api.handler(api.request("I want less carbs."));
  assert.equal(result.kind, "complete"); assert.doesNotMatch(result.message, /Which meal|\?/);
  assert.equal(api.commits.length, 1);
});
for (const proposal of [portions(200, 185), portions(250, 200), portions(100, 400)]) {
  test(`a no-op, carb increase or counteracting increase cannot be reported as success: ${JSON.stringify(proposal)}`, async () => {
    const api = harness([interpret([carbIntent()]), proposal, done()]);
    const request = api.request("less carbs"), before = structuredClone(request);
    await assert.rejects(api.handler(request), e => e.code === "failed-precondition" && e.details.reason === "action-goal-not-met");
    assert.deepEqual(api.commits, []); assert.deepEqual(request, before);
  });
}
test("model can correct a failed nutrient proposal using actual before/after feedback", async () => {
  const api = harness([interpret([carbIntent()]), portions(200, 185), done(), portions(140, 110), done()]);
  const result = await api.handler(api.request("less carbs"));
  assert.ok(sum(result.plan.meals).carbs < sum(currentPlan().meals).carbs);
  assert.ok(api.models[3].contents.at(-1).parts[0].functionResponse.response.issues.length);
});
test("database failure keeps the complete valid plan and cannot return a success", async () => {
  const api = harness([interpret([carbIntent()]), portions(140, 110), done()], { databaseError: true });
  const request = api.request("less carbs"), before = structuredClone(request);
  await assert.rejects(api.handler(request), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []); assert.deepEqual(request, before);
});
test("legacy ingredients are mapped to searched USDA records without changing unrelated ingredient data", async () => {
  const api = harness([interpret([carbIntent(["meal-1"])]), call("search_foods", { queries: ["cooked chicken", "cooked rice", "cooked broccoli"] }),
    call("get_meal_nutrition", { meals: [{ mealId: "meal-1", foodReferences: [0, 1, 2].map(i => ({ ingredientIndex: i, fdcId: 101 + i })) }] }),
    portions(140, null), done()]);
  const request = api.request("I don't need that much rice.");
  request.data.current.plan.meals[1].ingredients.forEach(i => { delete i.fdcId; });
  const result = await api.handler(request);
  assert.ok(result.plan.meals[1].nutrition.carbs < request.data.current.plan.meals[1].nutrition.carbs);
  assert.deepEqual(result.plan.meals[1].ingredients[0], request.data.current.plan.meals[1].ingredients[0]);
});
test("schedule and carbohydrate changes succeed together without resetting lunch time", async () => {
  const api = harness([interpret([{ kind: "schedule", mealIds: ["meal-1"], time: "13:30" }, carbIntent()]),
    call("set_meal_times", { updates: [{ mealId: "meal-1", time: "13:30" }] }), portions(140, 110), done()]);
  const result = await api.handler(api.request("Lunch is at 1:30 pm, and I want fewer carbs."));
  assert.equal(result.plan.meals[1].time, "13:30"); assert.ok(sum(result.plan.meals).carbs < sum(currentPlan().meals).carbs);
});
test("undo restores the exact previous reviewed plan, with no recipe regeneration", async () => {
  const api = harness([interpret([{ kind: "undo" }]), call("restore_plan", { versionId: "previous" }), done("Restored your previous plan.")]);
  const request = api.request("Change it back."); request.data.recentPlans = [{ versionId: "previous", plan: currentPlan() }];
  request.data.current.plan.meals[1].ingredients[1].amount = 140;
  request.data.current.plan.meals[1].nutrition = nutrition(request.data.current.plan.meals[1].ingredients);
  const result = await api.handler(request);
  assert.deepEqual(result.plan, currentPlan()); assert.deepEqual(api.details, []);
});
test("normal conversation stays conversational and does not change a current plan", async () => {
  const api = harness([call("interpret_request", { mode: "conversation", actions: [] }), call("finish", { kind: "conversation", message: "Fiber supports digestion." })]);
  const result = await api.handler(api.request("What is fiber?"));
  assert.equal(result.planChanged, false); assert.equal(result.plan, null); assert.deepEqual(result.receipts, []);
});

test("undo restores a reviewed snapshot without treating it as a new nutritional reduction", async () => {
  const api = harness([interpret([{ kind: "undo" }]), call("restore_plan", { versionId: "previous" }), done("Restored your previous plan.")]);
  const request = api.request("Change it back.");
  request.data.recentPlans = [{ versionId: "previous", plan: currentPlan() }];
  for (const index of [1, 3]) {
    const meal = request.data.current.plan.meals[index];
    meal.ingredients.forEach(i => { i.amount /= 4; });
    meal.nutrition = nutrition(meal.ingredients);
  }
  assert.ok(sum(currentPlan().meals).calories > sum(request.data.current.plan.meals).calories * 1.25);
  const result = await api.handler(request);
  assert.deepEqual(result.plan, currentPlan()); assert.deepEqual(api.details, []);
});
test("unknown current IDs or ingredient indices never widen an automatic edit", async () => {
  const api = harness([interpret([carbIntent(["meal-1"])]), call("adjust_ingredient_portions", {
    meals: [{ mealId: "meal-1", portions: [{ ingredientIndex: 99, grams: 100 }] }] }), done()]);
  await assert.rejects(api.handler(api.request("less carbs")), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []);
});

test("interpreted meal IDs must belong to the current plan", async () => {
  const api = harness([interpret([carbIntent(["invented-meal"])])]);
  await assert.rejects(api.handler(api.request("less carbs")));
  assert.deepEqual(api.commits, []);
});

test("tools cannot change a meal outside the interpreted adjustment scope", async () => {
  const api = harness([interpret([carbIntent(["meal-1"])]), portions(null, 100), done()]);
  await assert.rejects(api.handler(api.request("less carbs")), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []);
});

test("completed adjustments cannot append an unnecessary follow-up question", async () => {
  const api = harness([interpret([carbIntent()]), portions(140, 110),
    done("Reduced your carbs. What else would you like to change?"), done()]);
  const result = await api.handler(api.request("less carbs"));
  assert.doesNotMatch(result.message, /\?/);
  assert.equal(api.commits.length, 1);
});

for (const grams of [1, 25]) test(`automatic portions cannot bypass meal/day safety limits: ${grams}g`, async () => {
  const api = harness([interpret([carbIntent()]), call("adjust_ingredient_portions", {
    meals: ["meal-1", "meal-3"].map(mealId => ({ mealId,
      portions: [0, 1, 2].map(ingredientIndex => ({ ingredientIndex, grams })) })),
  }), done()]);
  const request = api.request("less carbs"), before = structuredClone(request);
  await assert.rejects(api.handler(request), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []); assert.deepEqual(request, before);
});
