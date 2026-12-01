const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions, instruction } = require("./coach_actions");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
const goals = { calories: 2000, protein: 150, carbs: 200, fat: 67 };
const food = { fdcId: 123, name: "Chicken, cooked", per100g: { calories: 165, protein: 31, carbs: 0, fat: 3.6 } };
const plan = () => ({ schemaVersion: 1, meals: structuredClone(fixture.meals).map((m, i) => ({ id: `meal-${i}`, ...m })) });
const call = (name, args = {}) => ({ parts: [{ functionCall: { name, args } }] });
const finish = (message = "Updated your lunch.", kind = "complete") => call("finish", { message, kind });
const meal = (mealId = "meal-1", grams = 150) => ({ mealId, name: "Chicken bowl", serving: `${grams} g`,
  ingredients: [{ fdcId: 123, grams }], instructions: ["Serve cooked chicken."] });
const input = (message = "My lunch break isn’t until 2 pm") => ({ auth: { uid: "owner" }, data: {
  schemaVersion: 1, requestId: "turn-1", message, currentDate: "2026-11-10", fallbackGoals: goals,
  current: { versionId: "current", plan: plan() }, history: [], recentPlans: [], focusMealIds: [],
} });
// Existing execution tests supply an explicit model-produced interpretation
// derived from their scripted operations, not from matching user phrases.
function scriptIntent(sequence) {
  const actions = [];
  const kinds = { set_meal_times: "schedule", edit_meals: "recipe", recalculate_nutrition: "recalculate",
    replace_plan: "generation", restore_plan: "undo", discard_plan: "discard", log_food: "log" };
  for (const response of sequence) for (const part of response?.parts ?? []) {
    const fn = part.functionCall, kind = kinds[fn?.name];
    if (!kind) continue;
    const ids = (fn.args.updates ?? fn.args.meals ?? fn.args.mealIds?.map(id => ({ mealId: id })) ?? [])
      .map(item => item.mealId).filter(id => /^meal-[0-3]$/.test(id));
    const action = { kind, ...(["schedule", "recipe", "recalculate"].includes(kind) ? { mealIds: [...new Set(ids.length ? ids : ["meal-1"])] } : {}) };
    if (kind === "generation") action.completeDay = fn.args.fullDay;
    if (!actions.some(a => JSON.stringify(a) === JSON.stringify(action))) actions.push(action);
  }
  if (actions.length) return { mode: "action", actions };
  if (sequence.some(s => s?.parts?.some(p => p.functionCall && !["finish", "search_foods"].includes(p.functionCall.name)))) {
    return { mode: "action", actions: [{ kind: "recipe", mealIds: ["meal-1"] }] };
  }
  const finish = sequence.flatMap(s => s?.parts ?? []).find(p => p.functionCall?.name === "finish")?.functionCall.args;
  if (finish?.kind === "clarification") return { mode: "clarification", actions: [], clarificationReason: "conflicting_time" };
  if (finish?.kind === "conversation") return { mode: "conversation", actions: [] };
  return { mode: "action", actions: [{ kind: "recipe", mealIds: ["meal-1"] }] };
}
function backend(sequence, { context = {}, commitError = false, cached = null, databaseFood = food, now, intentOverride } = {}) {
  const modelCalls = [], commits = [], quotas = [], reads = [], searches = [], details = [];
  let index = 0;
  sequence = [call("interpret_request", intentOverride ?? scriptIntent(sequence)), ...sequence];
  const handler = createCoachActions({ HttpsError, now,
    requireAuth: r => { if (!r.auth?.uid) throw new HttpsError("unauthenticated", "Sign in"); return r.auth.uid; },
    enforceRateLimit: async (...args) => quotas.push(args),
    callGemini: async options => {
      modelCalls.push(structuredClone(options));
      const value = sequence[index++] ?? finish();
      if (value instanceof Error) throw value;
      return value;
    },
    foodDatabase: {
      search: async (...args) => { searches.push(args); return Array.isArray(databaseFood) ? databaseFood : [databaseFood]; },
      get: async (...args) => { details.push(args); return Array.isArray(databaseFood) ? databaseFood.find(food => food.fdcId === args[0]) : databaseFood; },
    },
    store: {
      cached: async (...args) => { reads.push(args); return cached; },
      context: async (...args) => { reads.push(args); return { profile: null, goals: null, inventory: [], ...context }; },
      commit: async (...args) => { if (commitError) throw Error("database failure"); commits.push(args); return args[4]; },
    },
  });
  return { handler, modelCalls, commits, quotas, reads, searches, details };
}

test("plan action prompt asks for a brief confirmation and leaves answers available", async () => {
  const api = backend([finish("Fiber supports digestion.", "conversation")]);
  const result = await api.handler(input("What is fiber?"));
  assert.equal(result.kind, "conversation");
  assert.equal(result.message, "Fiber supports digestion.");
  assert.equal(api.modelCalls[0].systemInstruction, instruction);
  assert.match(instruction, /never repeat meal names, ingredients, times or\s+macros as a text plan/);
});
const newMeal = ingredients => ({ slot: "lunch", date: "2026-11-10", time: "12:30",
  name: "Chicken and rice", serving: "1 bowl", ingredients, instructions: ["Cook and serve."] });

test("semantic generation offers a choice before any food action or commit", async () => {
  const api = backend([call("replace_plan", { fullDay: false, meals: [newMeal([{ fdcId: 123, grams: 100 }])] }), finish()]);
  const request = input("Could you arrange food for tomorrow with more protein?");
  request.data.offerPlanningChoice = true;
  const result = await api.handler(request);
  assert.equal(result.kind, "planningChoice");
  assert.equal(result.planChanged, false);
  assert.equal(api.modelCalls.length, 1);
  assert.deepEqual(api.commits, []);
  assert.deepEqual(api.searches, []);
});
test("clear first-message plan offers a choice without trusting model classification", async () => {
  const api = backend([finish("Which meal?", "clarification")], { intentOverride: {
    mode: "clarification", actions: [], clarificationReason: "unclear_change" } });
  const request = input("plan my meals today");
  request.data.current = null;
  request.data.offerPlanningChoice = true;
  const result = await api.handler(request);
  assert.equal(result.kind, "planningChoice");
  assert.equal(result.baseVersion, null);
  assert.deepEqual(api.modelCalls, []);
  assert.deepEqual(api.commits, []);
});
test("selected mode executes original first-message plan despite invalid edit classification", async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [newMeal([{ fdcId: 123, grams: 100 }])] }), finish()],
  { intentOverride: { mode: "action", actions: [{ kind: "recipe", mealIds: ["missing-meal"] }] } });
  const request = input("plan lunch today");
  request.data.current = null;
  request.data.planningMode = "free";
  const result = await api.handler(request);
  assert.equal(result.kind, "complete");
  assert.equal(result.plan.meals[0].name, "Chicken and rice");
  assert.equal(api.modelCalls[0].contents[0].parts[0].text, request.data.message);
});
test("selected first-message full-day plan still requires complete-day validation", async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [newMeal([{ fdcId: 123, grams: 100 }])] }), finish()],
  { intentOverride: { mode: "clarification", actions: [], clarificationReason: "unclear_change" } });
  const request = input("plan my meals today");
  request.data.current = null;
  request.data.planningMode = "free";
  await assert.rejects(api.handler(request), error => error.details?.reason === "action-goal-not-met");
  assert.deepEqual(api.commits, []);
});
test("ordinary and cooking questions keep their concise conversational response with an active plan", async () => {
  const api = backend([finish("**Chicken bowl**\nIngredients:\n- 150 g chicken\nInstructions:\n1. Cook until safe.\n2. Serve.", "conversation")]);
  const request = input("How do I make the lunch in my plan?");
  request.data.offerPlanningChoice = true;
  const result = await api.handler(request);
  assert.equal(result.kind, "conversation");
  assert.match(result.message, /Ingredients:\n- 150 g chicken\nInstructions:\n1\./);
  assert.equal(result.planChanged, false);
  assert.deepEqual(api.commits[0][3], []);
  assert.match(api.modelCalls[0].systemInstruction, /answer without modifying the plan/);
});
test("active-plan adjustment bypasses planning choices", async () => {
  const api = backend([call("set_meal_times", { updates: [{ mealId: "meal-1", time: "13:30" }] }), finish("Moved lunch to 1:30 PM.")]);
  const request = input("Move lunch to 1:30"); request.data.offerPlanningChoice = true;
  const result = await api.handler(request);
  assert.equal(result.kind, "complete");
  assert.equal(result.plan.meals[1].time, "13:30");
});

test("free choice executes the original request with its dates and preferences", async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [{ ...newMeal([{ fdcId: 123, grams: 100 }]), date: "2026-11-11" }] }), finish()]);
  const request = input("Plan my meals tomorrow with more protein");
  request.data.planningMode = "free";
  const result = await api.handler(request);
  assert.equal(result.kind, "complete");
  assert.equal(result.plan.meals[0].nutrition.protein, 31);
  assert.equal(result.plan.meals[0].date, "2026-11-11");
  assert.equal(api.modelCalls[0].contents[0].parts[0].text, request.data.message);
  assert.equal(JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext.planningMode, "free");
});

test("Kitchen mode distinguishes empty inventory from unavailable data", async () => {
  const request = input("Plan my meals tomorrow"); request.data.planningMode = "kitchen";
  const empty = backend([]);
  const result = await empty.handler(request);
  assert.equal(result.kind, "kitchenEmpty");
  assert.match(result.message, /plan freely instead/);
  assert.deepEqual(empty.modelCalls, []);
  assert.deepEqual(empty.commits, []);
  const unavailable = backend([], { context: { inventory: null } });
  await assert.rejects(unavailable.handler(request), /Kitchen is unavailable/);
  assert.deepEqual(unavailable.modelCalls, []);
});

test("Kitchen mode validates owner inventory names and known gram quantities", async () => {
  const request = input("Plan lunch from my Kitchen"); request.data.planningMode = "kitchen";
  const stock = [{ id: "chicken", name: "Chicken", quantity: "1 kg", weightGrams: 150 },
    { id: "rice", name: "Rice", quantity: "200 g" }];
  const rice = { fdcId: 456, name: "Rice, cooked", per100g: { calories: 130, protein: 2.7, carbs: 28, fat: 0.3,
    sodium: 0, transFat: 0 } };
  const chicken = { ...food, per100g: { ...food.per100g, sodium: 80, transFat: 0, fiber: 0 } };
  const ingredients = [{ fdcId: 123, grams: 100, kitchenItemId: "chicken" },
    { fdcId: 456, grams: 50, kitchenItemId: "rice" }];
  const sequence = [call("search_foods", { queries: ["chicken", "rice"] }),
    call("replace_plan", { fullDay: false, meals: [newMeal(ingredients)] }), finish()];
  const api = backend(sequence, { context: { inventory: stock }, databaseFood: [chicken, rice] });
  const result = await api.handler(request);
  assert.equal(result.plan.meals[0].nutrition.sodium, 80);
  assert.equal(result.plan.meals[0].nutrition.transFat, 0);
  assert.equal(result.plan.meals[0].nutrition.fiber, undefined);
  assert.equal(result.plan.meals[0].nutrition.protein, 32.35);

  for (const bad of [
    [{ ...ingredients[0], kitchenItemId: "other" }, ingredients[1]],
    [{ ...ingredients[0], grams: 160 }, ingredients[1]],
  ]) {
    const rejected = backend([sequence[0], call("replace_plan", { fullDay: false,
      meals: [newMeal(bad)] }), finish()], { context: { inventory: stock }, databaseFood: [chicken, rice] });
    await assert.rejects(rejected.handler(request));
    assert.deepEqual(rejected.commits, []);
  }
});

test("Kitchen mode requires whole matching food words", async () => {
  const request = input("Plan lunch from my Kitchen"); request.data.planningMode = "kitchen";
  for (const name of ["Ham", "!!!"]) {
    const api = backend([call("search_foods", { queries: ["graham crackers"] }),
      call("replace_plan", { fullDay: false, meals: [newMeal([{ fdcId: 123, grams: 100, kitchenItemId: "pantry" }])] }),
      finish()], { context: { inventory: [{ id: "pantry", name, quantity: "100 g" }] },
      databaseFood: { ...food, name: "Graham crackers" } });
    await assert.rejects(api.handler(request), /Coach could not verify the requested change/);
    assert.deepEqual(api.commits, []);
  }
});

for (const message of ["My lunch break isn’t until 2 pm", "lunch @ 2 pls", "lnuch at two in the afternoon",
  "hey can we push that midday meal to 2? pm btw", "2pm lunch thx"]) {
  test(`natural input reaches model unchanged and executes time-only: ${message}`, async () => {
    const api = backend([call("set_meal_times", { updates: [{ mealId: "meal-1", time: "14:00" }] }), finish()]);
    const request = input(message), before = structuredClone(request);
    const result = await api.handler(request);
    assert.equal(result.plan.meals[1].time, "14:00");
    for (let i = 0; i < 4; i++) assert.deepEqual(result.plan.meals[i], { ...before.data.current.plan.meals[i], ...(i === 1 ? { time: "14:00" } : {}) });
    assert.equal(api.modelCalls[0].contents[0].parts[0].text, message);
    assert.equal(api.modelCalls[0].functionDeclarations[0].name, "interpret_request");
    assert.ok(api.modelCalls[1].functionDeclarations.some(t => t.name === "set_meal_times"));
    assert.deepEqual(api.searches, []);
    assert.deepEqual(request, before);
  });
}
for (const message of ["less carbs", "more protien", "make it healthier", "do the same for dinner"]) {
  test(`vague/contextual request uses real goals and focus, recalculating all macros: ${message}`, async () => {
    const api = backend([call("search_foods", { queries: ["cooked chicken"] }),
      call("edit_meals", { meals: [meal()] }), finish()], { context: { goals: { ...goals, protein: 170 } } });
    const request = input(message); request.data.focusMealIds = ["meal-1"];
    request.data.history = [{ role: "user", text: "Change lunch, then do dinner the same way." }];
    const result = await api.handler(request), current = result.plan.meals[1];
    assert.deepEqual(current.nutrition, { calories: 247.5, protein: 46.5, carbs: 0, fat: 5.4 });
    assert.equal(current.ingredients[0].fdcId, 123);
    assert.equal(current.time, "12:30");
    for (const i of [0, 2, 3]) assert.deepEqual(result.plan.meals[i], request.data.current.plan.meals[i]);
    const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
    assert.equal(context.goals.protein, 170);
    assert.equal(context.temporaryGoals, false);
    assert.deepEqual(context.focusMealIds, ["meal-1"]);
    assert.ok(api.modelCalls[0].contents[0].parts[0].text.includes("Change lunch"));
  });
}
test("multi-step recipe, schedule and log commit together only after finish", async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }), { parts: [
    { functionCall: { name: "set_meal_times", args: { updates: [{ mealId: "meal-1", time: "14:00" }] } } },
    { functionCall: { name: "edit_meals", args: { meals: [meal("meal-3")] } } },
    { functionCall: { name: "log_food", args: { fdcId: 123, grams: 100, date: "2026-11-10", slot: "lunch" } } },
  ] }, finish("Moved lunch to 2 PM, changed dinner, and logged 100 g chicken.")]);
  const result = await api.handler(input("Lunch at 2, swap dinner to chicken, and log the chicken I ate."));
  assert.deepEqual(result.receipts.map(r => r.tool), ["set_meal_times", "edit_meals", "log_food"]);
  assert.equal(result.plan.meals[1].time, "14:00");
  assert.equal(result.plan.meals[3].nutrition.protein, 46.5);
  assert.equal(api.commits.length, 1);
  assert.equal(api.commits[0][0], "owner");
  assert.deepEqual(api.commits[0][3][0].nutrition, food.per100g);
});
for (const message of ["What is fiber?", "thanks dude", "Is dinner at 8 too late?"]) {
  test(`active plan permits conversation without changing cards: ${message}`, async () => {
    const api = backend([finish("Fiber supports digestion.", "conversation")]);
    const result = await api.handler(input(message));
    assert.equal(result.message, "Fiber supports digestion.");
    assert.equal(result.planChanged, false); assert.equal(result.plan, null); assert.deepEqual(result.receipts, []);
  });
}
test("critical missing clock gets a focused clarification and preserves history", async () => {
  const api = backend([finish("Do you mean 2 AM or 2 PM?", "clarification")]);
  const result = await api.handler(input("Lunch at 2 AM or 2 PM?"));
  assert.equal(result.kind, "clarification"); assert.equal(result.planChanged, false);
  assert.deepEqual(result.receipts, []);
});
test("time-only undo restores known snapshot without regenerating foods", async () => {
  const api = backend([call("restore_plan", { versionId: "previous" }), finish("Put lunch back at 12:30 PM.")]);
  const request = input("change it back"); request.data.recentPlans = [{ versionId: "previous", plan: plan() }];
  request.data.current.plan.meals[1].time = "14:00";
  const result = await api.handler(request);
  assert.equal(result.plan.meals[1].time, "12:30"); assert.deepEqual(api.details, []);
});
test("portion edits on known food IDs refresh database values, ignoring client macros", async () => {
  const api = backend([call("edit_meals", { meals: [meal()] }), finish()]);
  const request = input("make that portion smaller");
  request.data.current.plan.meals[1].ingredients[0].fdcId = 123;
  request.data.current.plan.meals[1].nutrition.protein = 999;
  const result = await api.handler(request);
  assert.equal(result.plan.meals[1].nutrition.protein, 46.5);
  assert.equal(api.details.length, 1);
});
test("nutrition recalculation refreshes database values without changing actual food or portions", async () => {
  const api = backend([call("recalculate_nutrition", { mealIds: ["meal-1"] }), finish("Refreshed lunch nutrition from USDA.")]);
  const request = input("recalculate lunch nutrition");
  request.data.current.plan.meals[1].ingredients = [{ name: food.name, amount: 150, unit: "g", fdcId: 123 }];
  request.data.current.plan.meals[1].nutrition.protein = 999;
  const before = structuredClone(request.data.current.plan.meals[1]);
  const result = await api.handler(request);
  assert.deepEqual(result.plan.meals[1], { ...before, nutrition: { calories: 247.5, protein: 46.5, carbs: 0, fat: 5.4 } });
});
for (const [name, args] of [
  ["set_meal_times", { updates: [{ mealId: "other-user-meal", time: "14:00" }] }],
  ["set_meal_times", { updates: [{ mealId: "meal-1", time: "25:00" }] }],
  ["set_meal_times", { updates: [{ mealId: "meal-1", time: "14:00", owner: "victim" }] }],
  ["edit_meals", { meals: [{ ...meal(), nutrition: { protein: 999 } }] }],
  ["edit_meals", { meals: [{ ...meal(), ingredients: [{ fdcId: 9999999, grams: 100 }] }] }],
  ["edit_meals", { meals: [{ ...meal(), ingredients: [{ fdcId: 123, grams: -10 }] }] }],
  ["log_food", { fdcId: 9999, grams: 100, date: "2026-11-10", slot: "lunch" }],
  ["restore_plan", { versionId: "invented" }],
  ["delete_user", { uid: "victim" }],
]) test(`untrusted ${name} arguments cannot mutate app data: ${JSON.stringify(args)}`, async () => {
  const api = backend([call(name, args), finish("I need a valid meal or portion to do that.", "clarification")]);
  await assert.rejects(api.handler(input()), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []);
});
test("later invalid action prevents the entire staged batch from committing", async () => {
  const api = backend([call("set_meal_times", { updates: [{ mealId: "meal-1", time: "14:00" }] }),
    call("edit_meals", { meals: [meal()] })]); // No database lookup: edit fails.
  await assert.rejects(api.handler(input()), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []);
});
for (const context of [
  { profile: { allergies: ["chicken"], dietaryPreferences: [] } },
  { profile: { allergies: [], dietaryPreferences: ["vegetarian"] } },
  { profile: { allergies: [], dietaryPreferences: [], medicalConstraints: ["renal diet"] } },
]) test(`known dietary/medical constraints reject unsafe recipes: ${JSON.stringify(context)}`, async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }), call("edit_meals", { meals: [meal()] }),
    finish("That change conflicts with your dietary constraints.", "clarification")], { context });
  await assert.rejects(api.handler(input("chicken please")), e => e.code === "failed-precondition");
  assert.deepEqual(api.commits, []);
});
test("Coach applies dietary restrictions selected in the local Profile", async () => {
  const chicken = { ...food };
  const salmon = { ...food, fdcId: 456, name: "Salmon, cooked" };
  const recipe = (name, fdcId) => ({ ...newMeal([{ fdcId, grams: 100 }]), name,
    instructions: [`Cook the ${name.toLowerCase()}.`] });
  const api = backend([call("search_foods", { queries: ["chicken", "salmon"] }),
    call("replace_plan", { fullDay: false, meals: [recipe("Chicken", chicken.fdcId)] }),
    call("replace_plan", { fullDay: false, meals: [recipe("Salmon", salmon.fdcId)] }), finish()],
    { databaseFood: [chicken, salmon] });
  const request = input("Plan a pescatarian lunch.");
  request.data.localFoodPreferences = { likes: [], dislikes: [], dietaryPreferences: ["Pescatarian", "Dairy-free"] };
  const result = await api.handler(request);
  assert.equal(result.plan.meals[0].name, "Salmon");
  const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
  assert.deepEqual(context.profileFoodPreferences.dietaryPreferences, ["Pescatarian", "Dairy-free"]);
  assert.match(JSON.stringify(api.modelCalls[3].contents), /Action was not applied/);
});

test("full-day generation corrects actual portions before returning", async () => {
  const recipeFor = (slot, grams) => ({ name: "Balanced meal", serving: `${grams} g`, slot, date: "2026-11-10", time: "12:00",
    ingredients: [{ fdcId: 123, grams }], instructions: ["Serve."] });
  const slots = ["breakfast", "lunch", "dinner", "snack"];
  const api = backend([call("search_foods", { queries: ["balanced food"] }),
    call("replace_plan", { fullDay: true, meals: slots.map(s => recipeFor(s, 50)) }), finish(),
    call("replace_plan", { fullDay: true, meals: slots.map(s => recipeFor(s, 100)) }), finish("Created your full-day plan.")],
  { databaseFood: { ...food, name: "Balanced food", per100g: { calories: 500, protein: 37.5, carbs: 50, fat: 16.75 } } });
  const result = await api.handler(input("Plan my whole day"));
  assert.equal(result.plan.meals.reduce((sum, m) => sum + m.nutrition.calories, 0), 2000);
  assert.equal(api.modelCalls[4].contents.at(-1).parts[0].functionResponse.response.evaluation.withinTolerance, false);
  assert.equal(api.commits.length, 1);
});
test("function IDs and thought signatures survive tool round trips", async () => {
  const signature = { functionCall: { id: "call-abc", name: "set_meal_times", args: { updates: [{ mealId: "meal-1", time: "14:00" }] } }, thoughtSignature: "opaque-signature" };
  const api = backend([{ parts: [signature] }, finish()]);
  await api.handler(input());
  assert.deepEqual(api.modelCalls[2].contents.at(-2).parts[0], signature);
  assert.equal(api.modelCalls[2].contents.at(-1).parts[0].functionResponse.id, "call-abc");
});
test("failed logging commit never returns a completed action", async () => {
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("log_food", { fdcId: 123, grams: 100, date: "2026-11-10", slot: "lunch" }), finish()], { commitError: true });
  await assert.rejects(api.handler(input("log my chicken")), e => e.code === "unavailable");
});
test("cached logging request returns the same result without model/quota calls", async () => {
  const api = backend([], { cached: { schemaVersion: 1, message: "Logged." } });
  assert.equal((await api.handler(input())).message, "Logged.");
  assert.deepEqual(api.modelCalls, []); assert.deepEqual(api.quotas, []);
});
test("authentication and owner injection fail before context or provider calls", async () => {
  const api = backend([]), request = input(); delete request.auth;
  await assert.rejects(api.handler(request), e => e.code === "unauthenticated");
  request.auth = { uid: "owner" }; request.data.uid = "victim";
  await assert.rejects(api.handler(request), e => e.code === "invalid-argument");
  assert.deepEqual(api.reads, []); assert.deepEqual(api.modelCalls, []);
});
test("provider failure keeps draft and logs uncommitted", async () => {
  const api = backend([call("set_meal_times", { updates: [{ mealId: "meal-1", time: "14:00" }] }), new HttpsError("unavailable", "provider")]);
  await assert.rejects(api.handler(input()), e => e.code === "unavailable");
  assert.deepEqual(api.commits, []);
});

test("Gemini can remember food and equipment while changing only a recipe's cooking directions", async () => {
  const changes = [
    { operation: "dislike", items: ["Mushrooms"] },
    { operation: "like", items: ["Brown rice"] },
    { operation: "add_equipment", items: ["Air fryer", "Rice cooker"] },
  ];
  const instructions = ["Prepare | Pat the chicken dry and season it.", "Cook | Air fry and check for doneness."];
  const api = backend([
    call("update_preferences", { changes }),
    call("update_cooking_instructions", { meals: [{ mealId: "meal-1", instructions }] }),
    finish("Saved your preferences and updated the cooking directions."),
  ], { intentOverride: { mode: "action", actions: [{ kind: "preferences" }, { kind: "recipe", mealIds: ["meal-1"] }] } });
  const request = input("I dislike mushrooms, like brown rice, and have an air fryer and rice cooker. Air fry my lunch instead.");
  const result = await api.handler(request);
  assert.deepEqual(api.commits[0][5], changes);
  assert.match(JSON.stringify(api.modelCalls[2].contents), /Rice cooker/);
  assert.deepEqual(result.plan.meals[1], { ...request.data.current.plan.meals[1], instructions });
  assert.equal(result.planChanged, true);
});

test("planning keeps display names apart from USDA references and nutrition", async () => {
  const api = backend([
    call("search_foods", { queries: ["chicken breast"] }),
    call("replace_plan", { fullDay: false, meals: [newMeal([{ fdcId: 123, grams: 150, displayName: "Chicken breast" }])] }),
    finish("Your meal plan is ready."),
  ]);
  const output = await api.handler(input("Make me a new lunch."));
  assert.deepEqual(output.plan.meals[0].ingredients[0], {
    name: "Chicken, cooked", displayName: "Chicken breast", amount: 150, unit: "g", fdcId: 123,
  });
  assert.equal(output.plan.meals[0].nutrition.calories, 247.5);
});

test("Coach retries meal generation inside an overnight shift around the saved break", async () => {
  const shifts = [{ date: "2026-11-09", start: "22:00", end: "06:00", mealAccess: "breakOnly",
    breakStart: "03:00", breakEnd: "03:30" }];
  const lateMeal = time => ({ ...newMeal([{ fdcId: 123, grams: 100 }]), slot: "snack", time });
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [lateMeal("03:30")] }),
    call("replace_plan", { fullDay: false, meals: [lateMeal("03:05")] }), finish()]);
  const request = input("Plan a snack today");
  Object.assign(request.data, { current: null, planningMode: "free", workShifts: shifts });
  const result = await api.handler(request);
  assert.equal(result.kind, "complete");
  assert.equal(result.plan.meals[0].time, "03:05");
  assert.deepEqual(JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext.workShifts, shifts);
  assert.match(JSON.stringify(api.modelCalls[3].contents), /Choose a time when the user can eat/);
});

test("Coach keeps meals outside a no-meal shift and rejects malformed break times", async () => {
  const shift = { date: "2026-11-10", start: "09:00", end: "17:00", mealAccess: "none" };
  const api = backend([call("set_meal_times", { updates: [{ mealId: "meal-1", time: "14:00" }] }),
    call("set_meal_times", { updates: [{ mealId: "meal-1", time: "17:00" }] }), finish()]);
  const request = input("Move lunch around my shift");
  request.data.current.plan.meals[1].date = shift.date;
  request.data.workShifts = [shift];
  const result = await api.handler(request);
  assert.equal(result.plan.meals[1].time, "17:00");

  request.data.workShifts = [{ ...shift, mealAccess: "breakOnly", breakStart: "16:00", breakEnd: "17:30" }];
  await assert.rejects(api.handler(request), { code: "invalid-argument" });
});

test("Coach moves generated meals out of classes and their passing time", async () => {
  const day = "2026-11-10";
  const shifts = [
    { date: day, kind: "school", start: "08:30", end: "09:45", mealAccess: "anytime",
      mealTiming: { breakfast: "during" } },
    { date: day, kind: "school", start: "10:00", end: "11:15", mealAccess: "anytime" },
  ];
  const snack = time => ({ ...newMeal([{ fdcId: 123, grams: 100 }]), slot: "snack", time });
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [snack("09:50")] }),
    call("replace_plan", { fullDay: false, meals: [snack("11:15")] }), finish()]);
  const request = input("Plan a snack around my classes");
  Object.assign(request.data, { current: null, planningMode: "free", workShifts: shifts });
  const result = await api.handler(request);
  assert.equal(result.plan.meals[0].time, "11:15");
  assert.deepEqual(JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext.workShifts,
    [{ date: day, kind: "school", start: "08:30", end: "11:15", mealAccess: "none" }]);
  assert.match(JSON.stringify(api.modelCalls[3].contents), /Choose a time when the user can eat/);
});

test("strict cooking tools catch an oven instruction disguised as an air-fryer recipe", async () => {
  const permitted = ["Air fryer", "Rice cooker"];
  const base = { ...newMeal([{ fdcId: 123, grams: 100 }]), equipment: ["Air fryer"] };
  const oven = { ...base, instructions: ["Preheat the oven to 400°F."] };
  const airFryer = { ...base, instructions: ["Air fry | Cook in the air fryer at 400°F."] };
  const api = backend([call("search_foods", { queries: ["chicken"] }),
    call("replace_plan", { fullDay: false, meals: [oven] }),
    call("replace_plan", { fullDay: false, meals: [airFryer] }), finish()]);
  const request = input("Plan lunch today");
  Object.assign(request.data, { current: null, planningMode: "free",
    localKitchenEquipment: { tools: permitted, onlyAvailable: true } });
  const result = await api.handler(request);
  const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
  assert.deepEqual(context.kitchenEquipment.tools, permitted);
  assert.match(JSON.stringify(api.modelCalls[3].contents), /Use only the cooking tools/);
  assert.deepEqual(result.plan.meals[0].instructions, airFryer.instructions);
});

test("an empty strict tool list permits a no-cook meal", async () => {
  const base = { ...newMeal([{ fdcId: 123, grams: 100 }]), equipment: [] };
  const api = backend([call("search_foods", { queries: ["cooked chicken"] }),
    call("replace_plan", { fullDay: false, meals: [{ ...base, instructions: ["Slice the cooked chicken and serve cold."] }] }),
    finish()]);
  const request = input("Plan lunch today");
  Object.assign(request.data, { current: null, planningMode: "free",
    localKitchenEquipment: { tools: [], onlyAvailable: true } });
  const result = await api.handler(request);
  assert.equal(result.kind, "complete");
});

test("Coach equipment updates preserve the strict setting and return the changed list for Profile", async () => {
  const previous = { tools: ["Air fryer"], onlyAvailable: true };
  const api = backend([call("update_preferences", { changes: [{ operation: "add_equipment", items: ["Rice cooker"] }] }),
    finish("I added a rice cooker to your tools.")],
  { intentOverride: { mode: "action", actions: [{ kind: "preferences" }] } });
  const result = await api.handler({ ...input("I bought a rice cooker"),
    data: { ...input("I bought a rice cooker").data, localKitchenEquipment: previous } });
  assert.deepEqual(result.kitchenEquipmentUpdate, { previous,
    next: { tools: ["Air fryer", "Rice cooker"], onlyAvailable: true } });
});
