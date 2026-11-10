const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createMealPlanAdjust, selectTargets, validateCurrentPlan, validateReplacements } = require("./meal_plan_adjust");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
function plan() { return { ...structuredClone(fixture), meals: fixture.meals.map((m, i) => ({ id: `plan-${i}`, ...structuredClone(m) })) }; }
function replacement(meal = plan().meals[3]) {
  const value = structuredClone(meal);
  delete value.id;
  value.name = "Roasted chicken with quinoa";
  value.ingredients[0].name = "chicken";
  return { schemaVersion: 1, replacements: [{ mealId: meal.id, meal: value }] };
}
function backend({ result = replacement(), limited = false } = {}) {
  const quotas = [], calls = [];
  const handler = createMealPlanAdjust({ HttpsError,
    requireAuth: (r) => { if (!r.auth) throw new HttpsError("unauthenticated", "Sign in"); return r.auth.uid; },
    enforceRateLimit: async (...args) => { quotas.push(args); if (limited) throw new HttpsError("resource-exhausted", "Quota"); },
    callGemini: async (data) => { calls.push(data); return typeof result === "string" ? result : JSON.stringify(result); },
    parseJsonObject: JSON.parse,
  });
  return { handler, quotas, calls };
}
function request(message = "I don't like salmon") {
  return { auth: { uid: "owner" }, data: { schemaVersion: 1, message, currentPlan: plan() } };
}
test("adjustment requires auth before quota/provider", async () => {
  const api = backend();
  await assert.rejects(api.handler({ data: request().data }), e => e.code === "unauthenticated");
  assert.deepEqual(api.quotas, []);
  assert.deepEqual(api.calls, []);
});
test("adjustment rate limit precedes provider", async () => {
  const api = backend({ limited: true });
  await assert.rejects(api.handler(request()), e => e.code === "resource-exhausted");
  assert.deepEqual(api.quotas, [["owner", "ai"]]);
  assert.deepEqual(api.calls, []);
});
test("valid response returns only a replacement and targets salmon dinner", async () => {
  const api = backend();
  const result = await api.handler(request());
  assert.deepEqual(result, replacement());
  const sent = JSON.parse(api.calls[0].parts[0].text);
  assert.deepEqual(sent.targetMeals.map(m => m.id), ["plan-3"]);
  assert.deepEqual(sent.fixedMeals.map(m => m.id), ["plan-0", "plan-1", "plan-2"]);
  assert.equal(api.calls[0].jsonResponse, true);
  assert.match(api.calls[0].systemInstruction, /never regenerate a full plan/);
});
for (const [message, ids] of [
  ["Replace the salmon", ["plan-3"]], ["Make dinner vegetarian", ["plan-3"]],
  ["Make breakfast savory", ["plan-0"]], ["I don't want yogurt", ["plan-2"]],
  ["Make lunch higher protein", ["plan-1"]], ["Make dinner lower calorie", ["plan-3"]],
  ["Change the snack", ["plan-2"]], ["Replace lunch with chicken", ["plan-1"]],
  ["Make breakfast savory and dinner vegetarian", ["plan-0", "plan-3"]],
  ["Make me a meal plan for tomorrow", []],
  ["How much protein is in salmon?", []], ["Are walnuts healthy?", []],
  ["How many calories are in yogurt?", []], ["What is fiber?", []],
  ["Make it healthier", []], ["I don't like tofu", []],
]) test(`narrow targets: ${message}`, () => {
  assert.deepEqual(selectTargets(message, plan().meals).map(m => m.id), ids);
});
test("every salmon-containing meal is targeted, including ingredient-only matches", () => {
  const meals = plan().meals;
  meals[1].ingredients[0].name = "smoked salmon";
  const targets = selectTargets("I don't like salmon", meals);
  assert.deepEqual(targets.map(m => m.id), ["plan-1", "plan-3"]);
  const raw = { schemaVersion: 1, replacements: targets.map(m => replacement(m).replacements[0]) };
  assert.equal(validateReplacements(raw, targets, meals).replacements.length, 2);
});
for (const message of ["Make it healthier", "I don't like tofu", "What is fiber?"]) {
  test(`ambiguous/non-edit rejected without quota/provider: ${message}`, async () => {
    const api = backend();
    await assert.rejects(api.handler(request(message)), e => e.code === "invalid-argument");
    assert.deepEqual(api.calls, []);
    assert.deepEqual(api.quotas, []);
  });
}
const invalid = {
  version: r => { r.schemaVersion = 2; },
  empty: r => { r.replacements = []; },
  unknown: r => { r.replacements[0].mealId = "unknown"; },
  unrelated: r => { r.replacements[0].mealId = "plan-0"; },
  duplicate: r => { r.replacements.push(r.replacements[0]); },
  excessive: r => { r.replacements = Array(13).fill(r.replacements[0]); },
  macro: r => { delete r.replacements[0].meal.nutrition.protein; },
  negative: r => { r.replacements[0].meal.nutrition.fat = -1; },
  unknownNutrient: r => { r.replacements[0].meal.nutrition.fake = 3; },
  ingredients: r => { r.replacements[0].meal.ingredients = Array(33).fill(r.replacements[0].meal.ingredients[0]); },
  instructions: r => { r.replacements[0].meal.instructions = Array(21).fill("Step"); },
  zeroAmount: r => { r.replacements[0].meal.ingredients[0].amount = 0; },
  longName: r => { r.replacements[0].meal.name = "x".repeat(161); },
  wrongSlot: r => { r.replacements[0].meal.slot = "lunch"; },
  invalidSlot: r => { r.replacements[0].meal.slot = "brunch"; },
  date: r => { r.replacements[0].meal.date = "2026-02-30"; },
  reschedule: r => { r.replacements[0].meal.date = "2026-11-11"; },
  time: r => { r.replacements[0].meal.time = "24:00"; },
  size: r => { r.extra = "x".repeat(128001); },
};
for (const [label, change] of Object.entries(invalid)) test(`rejects ${label} replacement atomically`, async () => {
  const result = replacement(); change(result);
  const api = backend({ result });
  await assert.rejects(api.handler(request()), e => e.code === "internal" && e.details.reason === "unreadable-response");
});
test("rejects malformed JSON and unrelated full plans", async () => {
  for (const result of ["not JSON", "{", JSON.stringify(fixture)]) {
    await assert.rejects(backend({ result }).handler(request()), e => e.code === "internal");
  }
});
test("nonfinite nutrients fail the shared validator", () => {
  const meals = plan().meals, raw = replacement();
  raw.replacements[0].meal.nutrition.calories = Infinity;
  assert.throws(() => validateReplacements(raw, [meals[3]], meals));
});
test("current input rejects duplicate IDs, invalid plan schema and excessive meals", async () => {
  for (const change of [
    p => { p.meals[1].id = p.meals[0].id; },
    p => { p.meals[0].id = "users/other/private"; },
    p => { p.schemaVersion = 2; },
    p => { p.meals = Array(13).fill(p.meals[0]); },
    p => { p.meals[0].nutrition.calories = -1; },
  ]) {
    const req = request(); change(req.data.currentPlan);
    const api = backend();
    await assert.rejects(api.handler(req), e => e.code === "invalid-argument");
    assert.deepEqual(api.calls, []);
  }
  assert.equal(validateCurrentPlan(plan()).length, 4);
});
