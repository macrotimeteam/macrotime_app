"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");
const { createRestaurantLookup } = require("./coach_restaurant_food");

const day = "2026-11-30";
const nutrition = { calories: 400, protein: 30, carbs: 40, fat: 12 };
const goals = { calories: 2200, protein: 150, carbs: 250, fat: 70 };
const recipe = { id: "draft-lunch", name: "Chicken and rice", date: day, slot: "lunch", time: "12:30",
  serving: "1 bowl", nutrition, ingredients: [{ name: "Chicken", amount: 100, unit: "g" }], instructions: ["Cook the chicken."] };
const row = (id, patch = {}) => ({ id, name: "Oats", date: day, slot: "breakfast", time: "08:30", planned: false,
  serving: "1 bowl", servings: 1, nutrition, ...patch });
const call = (name, args) => ({ parts: [{ functionCall: { name, args } }] });
const interpret = (...actions) => call("interpret_request", { mode: "action", actions });
const finish = call("finish", { kind: "complete", message: "Updated your meals." });

const onlineBurger = {
  id: "online-menu-item", name: "In-N-Out Double-Double", serving: "1 burger",
  source: { name: "in-n-out.com", url: "https://www.in-n-out.com/menu/nutrition-info" },
  nutrition: { calories: 610, protein: 34, carbs: 42, fat: 34, sodium: 1670 },
};
const onlineFries = {
  id: "online-fries", name: "In-N-Out Animal Style Fries", serving: "1 order",
  source: { name: "nutrition.example.com", url: "https://nutrition.example.com/fries", estimated: true },
  nutrition: { calories: 750, protein: 15, carbs: 65, fat: 45 },
};
const orderIntent = (restaurant, items, slot, ...actions) => call("interpret_request", {
  mode: "action", actions: [{ kind: "log" }, ...actions],
  restaurantOrder: { restaurant, items: items.map(name => ({ name, servings: 1 })), date: day, slot },
});

function harness(steps, webResult = onlineBurger, { backgroundPlanning = false, per100g = nutrition, foods } = {}) {
  const modelCalls = [], commits = [], restaurantCalls = [];
  const handler = createCoachActions({ HttpsError, backgroundPlanning, requireAuth: () => "owner", enforceRateLimit: async () => {},
    callGemini: async args => {
      modelCalls.push(structuredClone(args));
      return steps.shift() ?? finish;
    },
    restaurantLookup: async (restaurant, item) => {
      restaurantCalls.push([restaurant, item]);
      return typeof webResult === "function" ? webResult(item) : webResult;
    },
    foodDatabase: { search: async () => foods ?? [{ fdcId: 1, name: "Chicken", per100g }] },
    store: { cached: async () => null, context: async () => ({ goals, inventory: [], profile: null }),
      commit: async (...args) => { commits.push(args); return args[4]; } },
  });
  const run = overrides => handler({ data: { schemaVersion: 1, requestId: "coach-test", currentDate: day,
    fallbackGoals: goals, message: "Plan my meals today", localMeals: [], ...overrides } });
  return { run, modelCalls, commits, restaurantCalls };
}

test("actual Double-Double replaces the saved lunch and active draft card", async () => {
  const api = harness([orderIntent("In-N-Out", ["Double-Double"], "lunch")]);
  const output = await api.run({ message: "I actually ate a Double-Double from In-N-Out for lunch",
    current: { versionId: "old", plan: { schemaVersion: 1, meals: [recipe] } },
    localMeals: [row("saved-lunch", { ...recipe, id: "saved-lunch", planned: true })] });
  assert.deepEqual(api.commits[0][3], []); // Only the local app changes its Meal Log.
  const actual = output.localChanges.upserts[0];
  assert.equal(actual.id, "saved-lunch");
  assert.equal(actual.planned, false);
  assert.equal(actual.time, "12:30");
  assert.equal(actual.nutrition.calories, 610);
  assert.equal(output.plan.meals[0].id, "draft-lunch");
  assert.equal(output.plan.meals[0].loggedEntryId, actual.id);
  assert.equal(output.plan.meals[0].nutrition.sodium, 1670);
  assert.equal(output.loggedMeals.length, 0);
  assert.deepEqual(api.restaurantCalls, [["In-N-Out", "Double-Double"]]);
  assert.equal(api.modelCalls.length, 1);
});

test("dinner shows each restaurant item before the next slot with independent Meal Log entries", async () => {
  const dinner = { ...recipe, id: "draft-dinner", slot: "dinner", time: "18:30" };
  const snack = { ...recipe, id: "draft-snack", slot: "snack", time: "21:00", name: "Yogurt" };
  const api = harness([orderIntent("In-N-Out", ["Double-Double", "Animal Style Fries"], "dinner")],
    item => item === "Double-Double" ? onlineBurger : onlineFries);
  const result = await api.run({ message: "I had an In-N-Out Double-Double and Animal Style fries for dinner.",
    current: { versionId: "old", plan: { schemaVersion: 1, meals: [dinner, snack] } },
    localMeals: [row("saved-dinner", { slot: "dinner", time: "18:30", planned: true })] });
  assert.deepEqual(api.restaurantCalls.map(call => call[1]), ["Double-Double", "Animal Style Fries"]);
  const [burger, fries, after] = result.plan.meals;
  assert.deepEqual([burger.name, fries.name, after.id], [onlineBurger.name, onlineFries.name, snack.id]);
  assert.equal(burger.id, dinner.id);
  assert.notEqual(fries.id, burger.id);
  assert.equal(fries.source.estimated, true);
  assert.deepEqual(result.plan.meals.slice(0, 2).map(meal => meal.nutrition.calories), [610, 750]);
  assert.deepEqual(result.localChanges.upserts.map(meal => [meal.id, meal.slot, meal.time, meal.nutrition.calories]),
    [[burger.loggedEntryId, "dinner", "18:30", 610], [fries.loggedEntryId, "dinner", "18:30", 750]]);
  assert.notEqual(fries.loggedEntryId, burger.loggedEntryId);
  assert.deepEqual(result.loggedMeals, []);
});

test("new planning uses the logged budget and corrects a duplicate slot", async () => {
  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: true, meals: [{ ...dinner, slot: "breakfast" }] }),
    call("replace_plan", { fullDay: true, meals: [dinner] }), finish]);
  const output = await api.run({ planningMode: "free", localMeals: [row("logged", { servings: 2 })] });
  assert.equal(api.modelCalls[0].functionDeclarations.some(tool => tool.name === "replace_plan"), true);
  const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
  assert.equal(context.remainingGoalsByDate[day].remaining.calories, 1400);
  assert.match(JSON.stringify(api.modelCalls[2].contents.at(-1)), /already has food logged/);
  assert.deepEqual(output.plan.meals.map(m => m.slot), ["dinner"]);
  assert.deepEqual(output.localChanges, { upserts: [], deletes: [] });
});

test("a multi-action turn edits, moves and deletes by saved identity", async () => {
  const api = harness([interpret({ kind: "edit_log", mealIds: ["edit"] },
    { kind: "move_log", mealIds: ["move"] }, { kind: "delete_log", mealIds: ["delete"] }),
    call("edit_logged_meal", { id: "edit", servings: 2 }),
    call("move_logged_meal", { id: "move", time: "14:15", slot: "lunch", date: "2026-12-01" }),
    call("delete_logged_meal", { id: "delete" }), finish]);
  const { localChanges } = await api.run({ message: "Double these oats, move my shake to lunch tomorrow and delete that snack.",
    localMeals: [row("edit"), row("move"), row("delete"), row("keep")] });
  assert.deepEqual(localChanges.deletes, ["delete"]);
  assert.deepEqual(localChanges.upserts.map(x => [x.id, x.slot, x.date, x.time, x.servings]),
    [["edit", "breakfast", day, "08:30", 2], ["move", "lunch", "2026-12-01", "14:15", 1]]);
});

test("correcting half a restaurant serving updates its quota and keeps both lunch entries", async () => {
  const burger = row("burger", { slot: "lunch", time: "13:00", name: onlineBurger.name,
    savedSource: onlineBurger.source, serving: onlineBurger.serving, nutrition: onlineBurger.nutrition });
  const fries = row("fries", { slot: "lunch", time: "13:00", name: onlineFries.name,
    savedSource: onlineFries.source, serving: onlineFries.serving, nutrition: onlineFries.nutrition });
  const entryCard = (row, source) => ({ ...recipe, ...row, id: "card-" + row.id, loggedEntryId: row.id,
    source, ingredients: [], instructions: [] });
  const dinner = { ...recipe, slot: "dinner", time: "19:00", ingredients: [{ fdcId: 1, grams: 100 }] };
  delete dinner.id;
  delete dinner.nutrition;
  const resultFor = meal => call("replace_plan", { fullDay: false, meals: [meal] });
  const api = harness([
    interpret({ kind: "edit_log", mealIds: ["fries"], servings: .5 }, { kind: "generation" }),
    resultFor(dinner),
    call("edit_logged_meal", { id: "fries", servings: 1 }),
    call("edit_logged_meal", { id: "fries", servings: .5 }),
    call("search_foods", { queries: ["Chicken"] }),
    resultFor({ ...dinner, date: "2026-12-01" }),
    resultFor(dinner),
    finish,
  ], onlineBurger, { backgroundPlanning: true });
  const result = await api.run({ currentDate: "2026-12-01", backgroundTurn: true,
    message: "I only ate half of the animal fries. Adjust the meal plan around that.",
    current: { versionId: "prior", plan: { schemaVersion: 1, meals: [
      entryCard(burger, burger.savedSource), entryCard(fries, fries.savedSource),
    ] } },
    localMeals: [burger, fries] });
  assert.deepEqual(result.localChanges.upserts.map(entry => [entry.id, entry.servings, entry.nutrition.calories]),
    [["fries", .5, 750]]);
  assert.deepEqual(result.plan.meals.slice(0, 2).map(meal => [meal.loggedEntryId, meal.nutrition.calories]),
    [["burger", 610], ["fries", 375]]);
  assert.equal(result.plan.meals[1].source.estimated, true);
  assert.equal(result.plan.meals[1].serving, "0.5 × 1 order");
  assert.equal(result.plan.meals[2].date, day);
  assert.deepEqual(api.restaurantCalls, []);
  const afterEdit = api.modelCalls[4].contents.at(-1).parts[0].functionResponse.response;
  assert.equal(afterEdit.remainingGoalsByDate[day].remaining.calories, 1215);
  assert.equal(afterEdit.requestedPlanDate, day);
});

test("new daily planning rejects macro overages, then improves the safe draft", async () => {
  const meal = grams => ({ date: day, slot: "dinner", time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams }], instructions: ["Cook the chicken."] });
  const replace = grams => call("replace_plan", { fullDay: true, meals: [meal(grams)] });
  const api = harness([call("search_foods", { queries: ["Chicken"] }),
    replace(400), replace(140)], onlineBurger, { backgroundPlanning: true });
  const logged = row("lunch", { slot: "lunch", nutrition: { calories: 1500, protein: 90, carbs: 140, fat: 78 } });
  const result = await api.run({ planningMode: "free", localMeals: [logged] });
  assert.equal(result.plan.meals[0].nutrition.calories, 476);
  assert.ok(result.plan.meals[0].nutrition.fat < 16.8);
  const rejected = api.modelCalls[2].contents.at(-1).parts[0].functionResponse.response;
  assert.deepEqual(rejected.daily[0].over, { calories: 900, protein: 60, carbs: 50 });
  assert.equal(rejected.daily[0].fixed.fat, 78);
});

test("a complete day with small gaps is fitted to all four targets using verified amounts", async () => {
  const foods = [
    { calories: 550, protein: 35, carbs: 70, fat: 17 },
    { calories: 790, protein: 55, carbs: 85, fat: 24 },
    { calories: 745, protein: 49, carbs: 76, fat: 28 },
    { calories: 115, protein: 11, carbs: 19, fat: 1 },
  ].map((per100g, i) => ({ name: `Ingredient ${i + 1}`, fdcId: i + 1, per100g }));
  const meals = ["breakfast", "lunch", "dinner", "snack"].map((slot, i) => ({
    date: day, slot, time: ["08:00", "12:00", "18:00", "20:00"][i],
    name: slot, serving: "1 serving (100 g)",
    ingredients: [{ fdcId: i + 1, grams: 99.55 }],
    instructions: ["Prepare | Cook for 10 minutes and portion the amount listed."],
  }));
  const api = harness([call("search_foods", { queries: ["Ingredients"] }),
    call("replace_plan", { fullDay: true, meals })], onlineBurger, { backgroundPlanning: true, foods });
  const result = await api.run({ planningMode: "free" });
  assert.equal(api.modelCalls.length, 2);
  for (const [key, goal] of Object.entries(goals)) {
    const total = result.plan.meals.reduce((sum, meal) => sum + meal.nutrition[key], 0);
    assert.ok(Math.abs(total - goal) < 1e-6, `${key}: ${total} vs ${goal}`);
  }
  for (const [i, meal] of result.plan.meals.entries()) {
    assert.ok(Math.abs(meal.ingredients[0].amount - 100) < 1e-6);
    assert.deepEqual(meal.instructions, meals[i].instructions);
  }
});

test("replanning after a restaurant lunch keeps both cards and uses its exact budget impact", async () => {
  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([orderIntent("In-N-Out", ["Double-Double", "Animal Style Fries"], "lunch", { kind: "generation" }),
    call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: true, meals: [dinner] }), finish],
    item => item === "Double-Double" ? onlineBurger : onlineFries);
  const output = await api.run({ message: "A Double-Double with Animal Style Fries",
    history: [
      { role: "user", text: "I already ate in n out for lunch. Can you replan the rest to hit my goals?" },
      { role: "assistant", text: "What did you order at In-N-Out? Include any sides or drinks you had." },
    ],
    offerPlanningChoice: true, current: { versionId: "old", plan: { schemaVersion: 1, meals: [recipe] } } });
  assert.deepEqual(output.plan.meals.map(m => [m.slot, m.nutrition.calories]), [["lunch", 610], ["lunch", 750], ["dinner", 340]]);
  assert.equal(output.plan.meals[0].loggedEntryId, output.localChanges.upserts[0].id);
  assert.equal(output.plan.meals[1].loggedEntryId, output.localChanges.upserts[1].id);
  const reply = api.modelCalls[1].contents.at(-1).parts[0].functionResponse.response;
  assert.equal(reply.remainingGoalsByDate[day].remaining.calories, 840);
});

test("an unverified restaurant version asks for its nutrition without changing a plan", async () => {
  const api = harness([orderIntent("In-N-Out", ["Double-Double Animal Style"], "lunch")], null);
  const result = await api.run({ message: "I ate an In-N-Out Double-Double Animal Style" });
  assert.equal(result.kind, "clarification");
  assert.equal(result.localChanges, undefined);
  assert.equal(api.commits.length, 0);
});

test("a restaurant without an order asks for the items before any lookup or replanning", async () => {
  const api = harness([call("interpret_request", { mode: "clarification", actions: [],
    clarificationReason: "missing_menu_item", restaurantOrder: { restaurant: "In-N-Out" } })]);
  const result = await api.run({ message: "I actually already ate in n out for lunch can you adjust my meal plan around that?",
    offerPlanningChoice: true, current: { versionId: "old", plan: { schemaVersion: 1, meals: [recipe] } } });
  assert.equal(result.kind, "clarification");
  assert.match(result.message, /What did you order at In-N-Out/);
  assert.equal(result.planChanged, false);
  assert.deepEqual(api.restaurantCalls, []);
});

test("the exact breakfast report logs grounded nutrition in the breakfast slot", async () => {
  const api = harness([orderIntent("In-N-Out", ["Double-Double"], "breakfast")]);
  const result = await api.run({ message: "i ate a double double at in n out this morning for breakfast",
    offerPlanningChoice: true, localMeals: [row("planned-eggs", { planned: true }), row("planned-oats", { planned: true })] });
  assert.equal(result.localChanges.upserts.length, 1);
  assert.equal(result.localChanges.upserts[0].slot, "breakfast");
  assert.equal(result.localChanges.upserts[0].nutrition.calories, 610);
  assert.deepEqual(result.localChanges.deletes, []);
  assert.equal(result.loggedMeals[0].source.url, onlineBurger.source.url);
  assert.deepEqual(api.restaurantCalls, [["In-N-Out", "Double-Double"]]);
});

test("Gemini web lookup accepts a source-grounded item from a restaurant outside the app", async () => {
  const name = "Sesame Rice Bowl";
  const json = JSON.stringify({ name, serving: "1 bowl", sourceHost: "example.com", sourceType: "official", nutrition });
  const reference = "https://www.example.com/menu/nutrition";
  const lookup = createRestaurantLookup({ callGemini: async options => {
    assert.equal(options.googleSearch, true);
    assert.match(options.parts[0].text, /Harbor Cafe.*Sesame Rice Bowl/);
    return { text: json, grounding: {
      groundingChunks: [{ web: { uri: reference } }],
      groundingSupports: [{ groundingChunkIndices: [0] }],
    } };
  } });
  const result = await lookup("Harbor Cafe", name, 20000);
  assert.deepEqual(result.source, { name: "www.example.com", url: reference, brand: "Harbor Cafe" });
  assert.deepEqual(result.nutrition, nutrition);
  const ungrounded = createRestaurantLookup({ callGemini: async options =>
    options.googleSearch ? { text: json } : "null" });
  assert.equal(await ungrounded("Harbor Cafe", name, 20000), null);
});

test("Gemini may ground an exact customized menu estimate in a third-party nutrition database", async () => {
  const item = "Animal Style Fries";
  const url = "https://foods.example.com/nutrition/animal-style-fries";
  const json = JSON.stringify({ name: "In-N-Out " + item, serving: "1 serving", sourceHost: "foods.example.com",
    sourceType: "estimate", nutrition: { calories: 740, protein: 18, carbs: 55, fat: 42 } });
  const lookup = createRestaurantLookup({ callGemini: async options => {
    assert.match(options.systemInstruction, /mark it estimate/);
    return { text: json, grounding: {
      groundingChunks: [{ web: { uri: url } }],
      groundingSupports: [{ groundingChunkIndices: [0] }],
    } };
  } });
  const side = await lookup("In-N-Out Burger", item, 20000);
  assert.equal(side.name, "In-N-Out Burger Animal Style Fries");
  assert.equal(side.source.estimated, true);
  const order = harness([orderIntent("In-N-Out", ["Double-Double", item], "lunch")],
    name => name === item ? side : onlineBurger);
  const result = await order.run({ message: "double double with animal fries",
    localMeals: [row("planned-lunch", { slot: "lunch", planned: true, time: "12:30" })] });
  assert.deepEqual(result.localChanges.upserts.map(meal => meal.nutrition.calories), [610, 740]);
  assert.match(result.message, /Animal Style Fries is estimated/);
  assert.equal(result.loggedMeals[1].source.estimated, true);
});
test("a Gemini ingredient estimate completes an order and its replan when there is no published label", async () => {
  const item = "Animal Style Fries";
  const lookup = createRestaurantLookup({ callGemini: async options => {
    if (options.googleSearch) return { text: "null" };
    assert.equal(options.jsonResponse, true);
    assert.match(options.parts[0].text, /In-N-Out.*Animal Style Fries/);
    return JSON.stringify({ name: item, serving: "1 order", components: [
      { name: "Fries", grams: 125, nutrition: { calories: 360, protein: 6, carbs: 49, fat: 15 } },
      { name: "Cheese, grilled onions, and spread", grams: 85,
        nutrition: { calories: 270, protein: 11, carbs: 8, fat: 22 } },
    ] });
  } });
  const side = await lookup("In-N-Out", item, 20000);
  assert.deepEqual(side.nutrition, { calories: 630, protein: 17, carbs: 57, fat: 37 });
  assert.equal(side.source.name, "Gemini (ingredient estimate)");
  assert.equal(side.source.estimated, true);

  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([orderIntent("In-N-Out", ["Double-Double", item], "lunch", { kind: "generation" }),
    call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: true, meals: [dinner] }), finish],
    name => name === item ? side : { ...onlineBurger, source: { ...onlineBurger.source, brand: "In-N-Out" } });
  const burger = row("saved-burger", { name: "In-N-Out Burger Double-Double®", date: day, slot: "lunch", time: "12:30",
    nutrition: onlineBurger.nutrition, serving: onlineBurger.serving,
    savedSource: { ...onlineBurger.source, brand: "In-N-Out Burger" } });
  const result = await api.run({
    message: "Use the Animal Style Fries and Double-Double to replan my meals.",
    history: [{ role: "assistant", text: "Logged In-N-Out Double-Double. I couldn't find sourced nutrition for Animal Style Fries." }],
    localMeals: [burger], current: { versionId: "draft", plan: { schemaVersion: 1, meals: [
      { ...recipe, name: burger.name, nutrition: burger.nutrition, serving: burger.serving,
        loggedEntryId: burger.id, source: burger.savedSource, instructions: [], ingredients: [] },
    ] } },
  });
  assert.deepEqual(result.localChanges.upserts.map(meal => [meal.name, meal.time]), [[side.name, "12:30"]]);
  assert.deepEqual(result.plan.meals.map(meal => [meal.slot, meal.nutrition.calories]),
    [["lunch", 610], ["lunch", 630], ["dinner", 340]]);
  assert.match(result.message, /Animal Style Fries is estimated/);
  assert.equal(api.modelCalls[1].functionDeclarations.some(tool => tool.name === "search_restaurant_foods"), false);
  const tool = api.modelCalls[1].contents.at(-1).parts[0].functionResponse.response;
  assert.equal(tool.remainingGoalsByDate[day].remaining.calories, 960);
});

test("restaurant logging tools label estimated nutrition in the finished turn", async () => {
  const api = harness([interpret({ kind: "log" }),
    call("search_restaurant_foods", { restaurant: "In-N-Out", item: "Animal Style Fries" }),
    call("log_restaurant_food", { restaurantId: onlineFries.id, servings: 1, date: day, slot: "lunch" }),
    finish], onlineFries);
  const result = await api.run({ message: "Log the Animal Style Fries for lunch." });
  assert.match(result.message, /Animal Style Fries is estimated/);
  assert.equal(result.loggedMeals[0].source.estimated, true);
});

test("a fresh order replans with two separate entries after both lookups need recovery", async () => {
  const side = "Animal Style Fries", main = "Double-Double";
  const lookup = createRestaurantLookup({ callGemini: async options => {
    const fries = options.parts[0].text.includes(side);
    if (options.googleSearch) {
      if (fries) throw new HttpsError("unavailable", "Temporary search outage");
      return { text: "null" };
    }
    if (!options.responseJsonSchema) {
      if (fries) throw new HttpsError("internal", "Unreadable result", { reason: "unreadable-response" });
      return '{"name":"Double-Double","serving":"1 burger","components":[]}';
    }
    assert.deepEqual(options.responseJsonSchema.properties.nutrition.required, ["calories", "protein", "carbs", "fat"]);
    return JSON.stringify({ name: fries ? side : main, serving: "1 order",
      nutrition: fries ? onlineFries.nutrition : onlineBurger.nutrition });
  } });
  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const menu = new Map(await Promise.all([side, main].map(async item => [item, await lookup("In-N-Out", item, 60000)])));
  const api = harness([orderIntent("In-N-Out", [side, main], "lunch", { kind: "generation" }),
    call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: false, meals: [dinner] }), finish], name => menu.get(name),
    { backgroundPlanning: true });
  const output = await api.run({ message: "I ate animal fries and a double double for lunch can you readjust my meal plan?",
    backgroundTurn: true, localMeals: [], history: [] });
  assert.deepEqual(output.localChanges.upserts.map(row => [row.name, row.slot, row.nutrition.calories]),
    [["In-N-Out Animal Style Fries", "lunch", 750], ["In-N-Out Double-Double", "lunch", 610]]);
  assert.deepEqual(output.plan.meals.map(meal => meal.slot), ["lunch", "lunch", "dinner"]);
  assert.equal(output.plan.meals.slice(0, 2).every(meal => meal.source.estimated), true);
  const tool = api.modelCalls[1].contents.at(-1).parts[0].functionResponse.response;
  assert.equal(tool.remainingGoalsByDate[day].remaining.calories, 840);
});

test("an unresolved item in a replan preserves the whole order for clarification", async () => {
  const api = harness([orderIntent("In-N-Out", ["Double-Double", "Unknown Fries"], "lunch", { kind: "generation" })],
    name => name === "Double-Double" ? onlineBurger : null);
  const output = await api.run({ message: "Replan around an In-N-Out Double-Double and Unknown Fries for lunch." });
  assert.equal(output.kind, "clarification");
  assert.match(output.message, /Unknown Fries/);
  assert.equal(output.localChanges, undefined);
  assert.equal(api.commits.length, 0);
});

test("an unclear item or inconsistent component nutrition has no Gemini estimate", async () => {
  const impossible = JSON.stringify({ name: "Special meal", serving: "1 plate", components: [
    { name: "Unknown", grams: 100, nutrition: { calories: 500, protein: 1, carbs: 1, fat: 1 } },
  ] });
  for (const candidate of ["null", impossible]) {
    const lookup = createRestaurantLookup({ callGemini: async options =>
      options.googleSearch ? { text: "null" } : candidate });
    assert.equal(await lookup("Generic Cafe", "Special meal", 20000), null);
  }
});

test("a missing side does not prevent the sourced items from logging", async () => {
  const api = harness([orderIntent("In-N-Out", ["Double-Double", "Animal Style Fries"], "lunch")],
    name => name === "Double-Double" ? onlineBurger : null);
  const result = await api.run({ message: "double double with animal fries" });
  assert.equal(result.kind, "complete");
  assert.equal(result.localChanges.upserts.length, 1);
  assert.match(result.message, /Logged In-N-Out Double-Double.*couldn’t identify a usable serving estimate for Animal Style Fries/);
});

test("plain today planning checks and acknowledges Meal Log before asking for a planning mode", async () => {
  const api = harness([]);
  const output = await api.run({ message: "Plan my meals for today", offerPlanningChoice: true,
    localMeals: [row("breakfast"), row("dinner", { planned: true, slot: "dinner", name: "Salmon plate" })] });
  assert.equal(output.kind, "planningChoice");
  assert.match(output.message, /Oats, Salmon plate.*plan around/);
  assert.equal(api.modelCalls.length, 0);
});

test("when today's logged and planned portions meet every target, ask about tomorrow without generating", async () => {
  const half = Object.fromEntries(Object.entries(goals).map(([key, value]) => [key, value / 2]));
  const api = harness([]);
  const localMeals = [row("breakfast", { nutrition: half }),
    row("dinner", { planned: true, slot: "dinner", nutrition: half })];
  for (const input of [{ offerPlanningChoice: true }, { planningMode: "free" }]) {
    const output = await api.run({ message: "Plan my meals for today", localMeals, ...input });
    assert.equal(output.kind, "conversation");
    assert.match(output.message, /already planned and fit your goals.*Did you mean tomorrow\?/);
    assert.equal(output.planChanged, false);
  }
  assert.equal(api.modelCalls.length, 0);
  const tomorrow = await api.run({ message: "Plan my meals for tomorrow", offerPlanningChoice: true, localMeals });
  assert.equal(tomorrow.kind, "planningChoice");
  assert.doesNotMatch(tomorrow.message, /already planned/);
});

test("planned portions lower the available budget and block generating over an occupied slot", async () => {
  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: true, meals: [{ ...dinner, slot: "lunch" }] }),
    call("replace_plan", { fullDay: true, meals: [dinner] }), finish]);
  await api.run({ planningMode: "free",
    localMeals: [row("breakfast"), row("lunch", { planned: true, slot: "lunch", servings: 1.5 })] });
  const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
  assert.equal(context.remainingGoalsByDate[day].remaining.calories, 1200);
  assert.deepEqual(context.remainingGoalsByDate[day].occupiedSlots, ["breakfast", "lunch"]);
  assert.match(JSON.stringify(api.modelCalls[2].contents.at(-1)), /already has food logged or planned/);
});

test("replanning a saved restaurant dinner restores a side without a card in the old draft", async () => {
  const newMeal = { date: day, slot: "snack", time: "20:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: false, meals: [newMeal] })], onlineBurger, { backgroundPlanning: true });
  const dinner = { slot: "dinner", time: "18:30" };
  const oldCard = { ...recipe, ...dinner, id: "draft-burger", loggedEntryId: "saved-burger",
    name: onlineBurger.name, serving: onlineBurger.serving, nutrition: onlineBurger.nutrition,
    ingredients: [], instructions: [], source: onlineBurger.source };
  const result = await api.run({ message: "Plan a snack around the double double and animal fries",
    current: { versionId: "old", plan: { schemaVersion: 1, meals: [oldCard] } }, planningMode: "free",
    localMeals: [
      row("saved-burger", { ...dinner, name: onlineBurger.name, serving: onlineBurger.serving, nutrition: onlineBurger.nutrition }),
      row("saved-fries", { ...dinner, name: onlineFries.name, serving: onlineFries.serving,
        nutrition: onlineFries.nutrition, savedSource: onlineFries.source }),
      row("other-day", { ...dinner, date: "2026-12-01", name: onlineFries.name,
        nutrition: onlineFries.nutrition, savedSource: onlineFries.source }),
    ] });
  assert.deepEqual(result.plan.meals.map(meal => [meal.slot, meal.loggedEntryId, meal.nutrition.calories]),
    [["dinner", "saved-burger", 610], ["dinner", "saved-fries", 750], ["snack", undefined, 400]]);
  assert.equal(result.plan.meals[1].source.estimated, true);
  assert.equal(result.localChanges, undefined);
  assert.deepEqual(api.restaurantCalls, []);
});

test("a request for closer protein rejects an over-budget draft and checks the replacement against saved food", async () => {
  const original = { ...recipe, slot: "dinner", time: "19:30",
    nutrition: { calories: 921, protein: 91.8, carbs: 120, fat: 10 } };
  const tomorrow = { ...recipe, date: "2026-12-01", id: "tomorrow-plan" };
  const item = grams => ({ date: day, slot: "dinner", time: "19:30", name: "Chicken with herbs",
    serving: "1 serving", ingredients: [{ fdcId: 1, grams }], instructions: ["Cook the chicken with herbs."] });
  const api = harness([
    call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: false, meals: [item(750)] }),
    call("replace_plan", { fullDay: false, meals: [item(404)] }),
  ], onlineBurger, { per100g: { calories: 120, protein: 25, carbs: 0, fat: 2 } });
  const output = await api.run({ message: "is this the closest you can get to my protein goals without going over my calories?",
    current: { versionId: "old", plan: { schemaVersion: 1, meals: [original, tomorrow] } },
    localMeals: [
      row("burger", { slot: "lunch", name: onlineBurger.name, savedSource: onlineBurger.source, nutrition: onlineBurger.nutrition }),
      row("fries", { slot: "lunch", name: onlineFries.name, savedSource: onlineFries.source, nutrition: onlineFries.nutrition }),
    ] });
  assert.match(JSON.stringify(api.modelCalls[2].contents.at(-1)), /exceeds the calorie limit/);
  assert.equal(output.kind, "complete");
  assert.match(output.message, /150 g of protein and 1,844.8 calories, 355.2 under/);
  assert.deepEqual(output.plan.meals.filter(meal => meal.date === day).map(meal => meal.nutrition.calories), [610, 750, 484.8]);
  assert.deepEqual(output.plan.meals.at(-1), tomorrow);
  assert.deepEqual(output.localChanges, { upserts: [], deletes: [] });
});

test("Coach reports the exact overage when it cannot verify a protein plan under the cap", async () => {
  const original = { ...recipe, slot: "dinner", time: "19:30",
    nutrition: { calories: 921, protein: 91.8, carbs: 120, fat: 10 } };
  const oversized = { date: day, slot: "dinner", time: "19:30", name: "Chicken with herbs",
    serving: "1 serving", ingredients: [{ fdcId: 1, grams: 900 }], instructions: ["Cook the chicken with herbs."] };
  const replace = call("replace_plan", { fullDay: false, meals: [oversized] });
  const api = harness([
    call("search_foods", { queries: ["Chicken"] }), replace, replace, replace,
  ], onlineBurger, { per100g: { calories: 120, protein: 25, carbs: 0, fat: 2 } });
  const output = await api.run({ message: "Get closer to my protein goal without going over calories",
    current: { versionId: "old", plan: { schemaVersion: 1, meals: [original] } },
    localMeals: [row("actual", { slot: "lunch", nutrition: { calories: 1360, protein: 49, carbs: 107, fat: 79 } })] });
  assert.equal(output.kind, "conversation");
  assert.equal(output.planChanged, false);
  assert.match(output.message, /140.8 g of protein and 2,281 calories, 81 over/);
  assert.match(output.message, /couldn’t verify a better version/);
});

test("revising a saved plan budgets its draft once and keeps unrelated meals fixed", async () => {
  const correction = "Move lunch to 1:15 PM";
  const api = harness([
    interpret({ kind: "schedule", mealIds: [recipe.id], time: "13:15" }),
    call("set_meal_times", { updates: [{ mealId: recipe.id, time: "13:15" }] }),
    finish,
  ]);
  const result = await api.run({
    message: correction,
    current: { versionId: "saved-plan", plan: { schemaVersion: 1, meals: [recipe] } },
    localMeals: [
      row("plan-draft-lunch", { slot: "lunch", planned: true }),
      row("unrelated-plan", { slot: "dinner", planned: true }),
      row("eaten-breakfast"),
    ],
  });
  const context = JSON.parse(api.modelCalls[0].contents.at(-1).parts.at(-1).text).applicationContext;
  assert.deepEqual(context.editableSavedPlanEntries, ["plan-draft-lunch"]);
  assert.deepEqual(context.remainingGoalsByDate[day].occupiedSlots, ["dinner", "breakfast"]);
  assert.equal(context.remainingGoalsByDate[day].remaining.calories, 1400);
  assert.equal(result.plan.meals[0].id, recipe.id);
  assert.equal(result.plan.meals[0].time, "13:15");
  assert.deepEqual(result.localChanges, { upserts: [], deletes: [] });
});
