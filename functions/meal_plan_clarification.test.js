const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createMealPlanAdjust, selectTargets } = require("./meal_plan_adjust");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
const cases = require("../test/features/ai_coach/fixtures/meal_plan_clarification_cases.json");

function plan() {
  const raw = structuredClone(fixture);
  raw.meals.forEach((meal, i) => { meal.id = `plan-${i}`; });
  raw.meals[3].name = "Baked Cod with Asparagus and Brown Rice";
  raw.meals[3].ingredients = [
    { name: "cod", amount: 150, unit: "g" },
    { name: "asparagus", amount: 100, unit: "g" },
    { name: "brown rice", amount: 150, unit: "g" },
  ];
  raw.meals[3].instructions = ["Bake the cod and asparagus until cooked.", "Serve with cooked brown rice."];
  return raw;
}
function request(clarification = "black cod") {
  return { auth: { uid: "owner" }, data: { schemaVersion: 1, message: "I don't like fish", clarification, currentPlan: plan() } };
}
function replacement() {
  const meal = { ...plan().meals[3], name: "Roasted chicken with rice",
    ingredients: [{ name: "chicken", amount: 150, unit: "g" }],
    instructions: ["Roast chicken thoroughly and serve with rice."] };
  delete meal.id;
  return { schemaVersion: 1, replacements: [{ mealId: "plan-3", meal }] };
}
function backend({ result = replacement(), limited = false } = {}) {
  const calls = [], quotas = [];
  const handler = createMealPlanAdjust({ HttpsError,
    requireAuth: r => { if (!r.auth) throw new HttpsError("unauthenticated", "Sign in"); return r.auth.uid; },
    enforceRateLimit: async (...args) => { quotas.push(args); if (limited) throw new HttpsError("resource-exhausted", "Quota"); },
    callGemini: async data => { calls.push(data); return JSON.stringify(result); },
    parseJsonObject: JSON.parse,
  });
  return { handler, calls, quotas };
}
for (const entry of cases) test(`shared clarification matching: ${entry.input}`, () => {
  const meals = plan().meals;
  assert.deepEqual(selectTargets("I don't like fish", meals, entry.input).map(m => m.id),
    meals.filter(m => entry.slots.includes(m.slot)).map(m => m.id));
});
test("original fish exclusion and black cod clarification both reach the structured provider", async () => {
  const api = backend(), input = request();
  const before = structuredClone(input);
  const result = await api.handler(input);
  assert.deepEqual(result, replacement());
  assert.deepEqual(input, before);
  assert.deepEqual(api.quotas, [["owner", "ai"]]);
  assert.equal(api.calls[0].jsonResponse, true);
  const sent = JSON.parse(api.calls[0].parts[0].text);
  assert.equal(sent.message, "I don't like fish");
  assert.equal(sent.clarification, "black cod");
  assert.deepEqual(sent.targetMeals.map(m => m.id), ["plan-3"]);
  assert.deepEqual(sent.fixedMeals, input.data.currentPlan.meals.slice(0, 3).map(m => ({ ...m, time: m.time, date: m.date })));
  assert.match(api.calls[0].systemInstruction, /preserve all original constraints/);
  assert.match(api.calls[0].systemInstruction, /NON-FISH/);
  assert.equal(Object.hasOwn(result, "meals"), false);
});
test("clarified request still requires auth before quota/provider", async () => {
  const api = backend(), input = request(); delete input.auth;
  await assert.rejects(api.handler(input), e => e.code === "unauthenticated");
  assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, []);
});
test("clarified request still enforces quota before provider", async () => {
  const api = backend({ limited: true });
  await assert.rejects(api.handler(request()), e => e.code === "resource-exhausted");
  assert.deepEqual(api.quotas, [["owner", "ai"]]); assert.deepEqual(api.calls, []);
});
for (const clarification of [true, 42, [], {}, "", "   ", "x".repeat(4001)]) {
  test(`rejects invalid clarification ${typeof clarification}/${String(clarification).length}`, async () => {
    const api = backend();
    await assert.rejects(api.handler(request(clarification)), e => e.code === "invalid-argument");
    assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, []);
  });
}
for (const clarification of ["tofu", "my meal", "fish", "cod or chicken", "chicken dinner"]) {
  test(`unresolved clarification never reaches provider: ${clarification}`, async () => {
    const api = backend();
    await assert.rejects(api.handler(request(clarification)), e => e.code === "invalid-argument");
    assert.deepEqual(api.calls, []); assert.deepEqual(api.quotas, []);
  });
}
test("clarification cannot turn a factual question into an edit", async () => {
  const api = backend(), input = request(); input.data.message = "How much protein is in cod?";
  await assert.rejects(api.handler(input), e => e.code === "invalid-argument");
  assert.deepEqual(api.calls, []);
});
test("optional clarification keeps original single-turn requests backward compatible", async () => {
  for (const clarification of [undefined, null]) {
    const api = backend(), input = request(clarification);
    input.data.message = "Replace the cod";
    if (clarification === undefined) delete input.data.clarification;
    const result = await api.handler(input);
    assert.equal(result.replacements[0].mealId, "plan-3");
    assert.equal(Object.hasOwn(JSON.parse(api.calls[0].parts[0].text), "clarification"), false);
  }
});
for (const id of ["unknown", "plan-0", "plan-1", "plan-2"]) {
  test(`clarified response rejects unknown or unrelated ID: ${id}`, async () => {
    const result = replacement(); result.replacements[0].mealId = id;
    await assert.rejects(backend({ result }).handler(request()), e => e.code === "internal");
  });
}
test("different equally strong food matches stay ambiguous", () => {
  const meals = plan().meals; meals[0].name = "Black bean breakfast";
  assert.deepEqual(selectTargets("I don't like fish", meals, "black cod"), []);
  assert.deepEqual(selectTargets("I don't like fish", meals, "cod dinner").map(m => m.id), ["plan-3"]);
});
test("identical cod token can identify multiple cod meals", () => {
  const meals = plan().meals; meals[1].ingredients[0].name = "cod";
  assert.deepEqual(selectTargets("I don't like fish", meals, "cod").map(m => m.id), ["plan-1", "plan-3"]);
});
