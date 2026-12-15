"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");

const day = "2026-12-14";
const goals = { calories: 2200, protein: 150, carbs: 250, fat: 70 };
const unexpected = () => { throw Error("No external call is needed"); };
function run(message, input = {}) {
  const actions = createCoachActions({
    HttpsError, freeMode: true, basicMealPlanning: true, backgroundPlanning: true,
    requireAuth: () => "owner", enforceRateLimit: async () => {}, callGemini: unexpected,
    restaurantLookup: unexpected, foodDatabase: { search: unexpected, get: unexpected },
    store: { cached: async () => null, context: async () => ({ inventory: [] }),
      commit: async (_, _id, _hash, _logs, output) => output },
  });
  return actions({ data: { schemaVersion: 1, requestId: "free-coach-request", backgroundTurn: true,
    message, currentDate: day, currentTime: "13:00", fallbackGoals: goals, localMeals: [], ...input } });
}

test("logs both restaurant items and replans around their sourced or estimated nutrition", async () => {
  const result = await run("I actually ate animal fries and a double double for lunch can you readjust my meal plan?");
  assert.equal(result.kind, "complete");
  assert.match(result.message, /rebalance/);
  assert.equal(result.localChanges.upserts.length, 2);
  assert.deepEqual(result.plan.meals.filter(meal => meal.loggedEntryId)
    .map(meal => meal.nutrition.calories), [680, 610]);
  assert.equal(result.plan.meals.find(meal => /Animal Style/.test(meal.name)).source.estimated, true);
  assert.equal(result.plan.meals.filter(meal => !meal.loggedEntryId)
    .every(meal => meal.time >= "13:00" && meal.slot !== "lunch"), true);
});

test("updates an existing half-serving and keeps the other food", async () => {
  const row = (id, name, nutrition) => ({ id, name, date: day, slot: "lunch", time: "12:30", planned: false,
    serving: "1 order", servings: 1, savedSource: { name: "Menu", url: "https://example.com/menu" }, nutrition });
  const result = await run("I only ate half of the animal fries. Adjust the meal plan around that.", {
    localMeals: [row("burger", "Double-Double", { calories: 610, protein: 34, carbs: 42, fat: 34 }),
      row("fries", "Animal Style Fries", { calories: 680, protein: 14, carbs: 62, fat: 41 })],
  });
  assert.equal(result.kind, "complete");
  assert.deepEqual(result.localChanges.upserts.map(row => [row.id, row.servings]), [["fries", .5]]);
  assert.equal(result.plan.meals.find(meal => meal.loggedEntryId === "fries").nutrition.calories, 340);
  assert.equal(result.plan.meals.find(meal => meal.loggedEntryId === "burger").nutrition.calories, 610);
});

test("asks for clarification when an order includes an unsupported item", async () => {
  const result = await run("I ate a double double, animal fries, and a milkshake for lunch.");
  assert.equal(result.kind, "clarification");
  assert.equal(result.localChanges, undefined);
});

test("reduces planned carbs and respects class hours for rescheduling", async () => {
  const draft = await run("Plan my meals", { planningMode: "free", backgroundTurn: undefined });
  const input = { current: { versionId: "old-draft", plan: draft.plan } };
  const adjusted = await run("Lower the carbs in dinner.", input);
  assert.equal(adjusted.kind, "complete");
  const carbs = result => result.plan.meals.find(meal => meal.slot === "dinner").nutrition.carbs;
  assert.ok(carbs(adjusted) < carbs(draft));
  const moved = await run("Move dinner to 7:30 PM", input);
  assert.equal(moved.plan.meals.find(meal => meal.slot === "dinner").time, "19:30");
  const conflict = await run("Move dinner to 7:30 PM", {
    ...input, workShifts: [{ date: day, start: "19:00", end: "21:00", kind: "school", mealAccess: "none" }],
  });
  assert.equal(conflict.kind, "clarification");
  assert.equal(conflict.planChanged, false);
});
