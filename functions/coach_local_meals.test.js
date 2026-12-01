"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");
const { findRestaurantFoods } = require("./coach_restaurant_food");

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

function harness(steps) {
  const modelCalls = [], commits = [];
  const handler = createCoachActions({ HttpsError, requireAuth: () => "owner", enforceRateLimit: async () => {},
    callGemini: async args => {
      modelCalls.push(structuredClone(args));
      return steps.shift() ?? finish;
    },
    foodDatabase: { search: async () => [{ fdcId: 1, name: "Chicken", per100g: nutrition }] },
    store: { cached: async () => null, context: async () => ({ goals, inventory: [], profile: null }),
      commit: async (...args) => { commits.push(args); return args[4]; } },
  });
  const run = overrides => handler({ data: { schemaVersion: 1, requestId: "coach-test", currentDate: day,
    fallbackGoals: goals, message: "Plan my meals today", localMeals: [], ...overrides } });
  return { run, modelCalls, commits };
}

test("actual Double-Double replaces the saved lunch and active draft card", async () => {
  const api = harness([interpret({ kind: "log" }),
    call("search_restaurant_foods", { query: "In n out double double burger" }),
    call("log_restaurant_food", { restaurantId: "in-n-out-double-double", servings: 1, date: day, slot: "lunch" }), finish]);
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
  assert.deepEqual(findRestaurantFoods("In-N-Out Double-Double animal style"), []);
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

test("replanning after a restaurant lunch keeps that card and uses its exact budget impact", async () => {
  const dinner = { slot: "dinner", date: day, time: "19:00", name: "Chicken bowl", serving: "1 bowl",
    ingredients: [{ fdcId: 1, grams: 100 }], instructions: ["Cook the chicken."] };
  const api = harness([interpret({ kind: "log" }, { kind: "generation", completeDay: true }),
    call("log_restaurant_food", { restaurantId: "in-n-out-double-double", servings: 1, date: day, slot: "lunch" }),
    call("search_foods", { queries: ["Chicken"] }),
    call("replace_plan", { fullDay: true, meals: [dinner] }), finish]);
  const output = await api.run({ message: "I had a Double-Double at In-N-Out for lunch. Can you replan the rest to hit my goals?",
    offerPlanningChoice: true, current: { versionId: "old", plan: { schemaVersion: 1, meals: [recipe] } } });
  assert.deepEqual(output.plan.meals.map(m => [m.slot, m.nutrition.calories]), [["lunch", 610], ["dinner", 400]]);
  assert.equal(output.plan.meals[0].loggedEntryId, output.localChanges.upserts[0].id);
  const reply = api.modelCalls[2].contents.at(-1).parts[0].functionResponse.response;
  assert.equal(reply.remainingGoalsByDate[day].remaining.calories, 1590);
});

test("an unverified restaurant version asks for its nutrition without changing a plan", async () => {
  const api = harness([interpret({ kind: "log" }),
    call("search_restaurant_foods", { query: "In-N-Out Double-Double Animal Style" }),
    call("finish", { kind: "clarification", message: "Can you share its nutrition label?" })]);
  const result = await api.run({ message: "I ate an In-N-Out Double-Double Animal Style" });
  assert.equal(result.kind, "clarification");
  assert.equal(result.localChanges, undefined);
  assert.equal(api.commits.length, 0);
});
