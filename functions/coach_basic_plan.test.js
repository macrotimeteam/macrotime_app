"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createCoachActions } = require("./coach_actions");

const today = "2026-12-14";
const goals = { calories: 2200, protein: 150, carbs: 250, fat: 70 };
const noProvider = () => { throw new Error("Basic planning must avoid Gemini and external food lookups"); };

function plan(context = {}, options = {}) {
  const generate = createCoachActions({ HttpsError, backgroundPlanning: true, basicMealPlanning: true,
    requireAuth: () => "owner", enforceRateLimit: async () => {}, callGemini: noProvider,
    foodDatabase: { search: noProvider, get: noProvider },
    store: { cached: async () => null, context: async (_, date, flags) => {
      assert.equal(date, today);
      assert.equal(flags.includePlanningProfile, true);
      return { inventory: [], ...context };
    }, commit: noProvider } });
  return generate({ data: { schemaVersion: 1, requestId: "basic-plan-test", currentDate: today,
    fallbackGoals: goals, message: "Plan my meals", planningMode: "free", localMeals: [], ...options } });
}

function sums(meals) {
  return Object.fromEntries(Object.keys(goals).map(key => [key, meals.reduce((sum, meal) => sum + meal.nutrition[key], 0)]));
}

test("plans a full day with sourced portions near all four targets without a provider", async () => {
  const result = await plan();
  assert.equal(result.kind, "complete");
  assert.deepEqual(result.plan.meals.map(meal => meal.slot), ["breakfast", "lunch", "snack", "dinner"]);
  assert.ok(result.plan.meals.every(meal => meal.date === today && meal.ingredients.every(item => item.fdcId && item.amount >= 1)));
  for (const [key, value] of Object.entries(sums(result.plan.meals))) {
    assert.ok(value >= goals[key] * .97 && value <= goals[key] + 1e-6, `${key}: ${value}`);
  }
  assert.equal(result.localChanges, undefined);
});

test("honors the latest Profile restrictions, avoids class, and keeps separate logged items", async () => {
  const row = (id, name, nutrition) => ({ id, name, date: today, slot: "lunch", time: "12:30", planned: false,
    serving: "1 order", servings: 1, savedSource: { name: "Menu", url: "https://example.com/menu" }, nutrition });
  const result = await plan({ planningProfile: { allergies: ["Milk", "Tree nuts"], dietaryPreferences: ["Vegan"] } }, {
    localMeals: [row("burger", "Double-Double", { calories: 610, protein: 34, carbs: 42, fat: 34 }),
      row("fries", "Animal Style Fries", { calories: 385, protein: 8, carbs: 32, fat: 23 })],
    workShifts: [{ date: today, start: "08:00", end: "11:00", kind: "school", mealAccess: "none" }],
  });
  assert.equal(result.kind, "complete");
  assert.deepEqual(result.plan.meals.filter(meal => meal.loggedEntryId).map(meal => meal.loggedEntryId), ["burger", "fries"]);
  for (const meal of result.plan.meals.filter(meal => !meal.loggedEntryId)) {
    assert.notEqual(meal.slot, "lunch");
    assert.ok(meal.time < "08:00" || meal.time >= "11:00");
    assert.doesNotMatch(JSON.stringify(meal.ingredients), /yogurt|walnuts|chicken|egg|salmon|tuna/i);
  }
  for (const [key, value] of Object.entries(sums(result.plan.meals))) assert.ok(value <= goals[key] + 1e-6);
});

test("supports tomorrow and Kitchen-only quantities with exact preparation matches", async () => {
  const options = { message: "Plan snack tomorrow", planningMode: "kitchen" };
  const inventory = [{ id: "apple", name: "Apple", quantity: "150 g" },
    { id: "nuts", name: "Walnuts", weightGrams: 20 }];
  const result = await plan({ inventory }, options);
  assert.equal(result.kind, "complete");
  const [meal] = result.plan.meals;
  assert.equal(meal.date, "2026-12-15");
  assert.equal(meal.slot, "snack");
  assert.ok(meal.ingredients.find(item => item.name === "Apple").amount <= 150 + 1e-6);
  assert.ok(meal.ingredients.find(item => item.name === "Walnuts").amount <= 20 + 1e-6);
  const unavailable = await plan({ inventory: [{ ...inventory[0], quantity: "1 bag" }, inventory[1]] }, options);
  assert.equal(unavailable.kind, "kitchenEmpty");
});

test("asks for a supported request instead of silently dropping a one-time restriction", async () => {
  const result = await plan({}, { message: "Plan my meals today without bananas" });
  assert.equal(result.kind, "clarification");
  assert.equal(result.planChanged, false);
});
