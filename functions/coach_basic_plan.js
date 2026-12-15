"use strict";

const { foods, recipes } = require("./coach_basic_recipes");
const { fitDayPortions } = require("./coach_plan_fit");
const { conflictingShift } = require("./coach_work_schedule");
const { checkCookingEquipment } = require("./coach_kitchen_equipment");

const macros = ["calories", "protein", "carbs", "fat"];
const slots = { breakfast: [360, 480, 690], lunch: [630, 750, 960],
  snack: [840, 960, 1320], dinner: [960, 1110, 1365] };
const around = { calories: 0, protein: 12, carbs: 12, fat: 5 };
const words = value => String(value ?? "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
const clock = minute => `${String(Math.floor(minute / 60)).padStart(2, "0")}:${String(minute % 60).padStart(2, "0")}`;
const minuteOf = time => Number(time.slice(0, 2)) * 60 + Number(time.slice(3, 5));
const clockSearch = Object.fromEntries(Object.entries(slots).map(([slot, [start, preferred, end]]) => [slot,
  Array.from({ length: end - start + 1 }, (_, i) => start + i)
    .sort((a, b) => Math.abs(a - preferred) - Math.abs(b - preferred)),
]));

function planningScope(message, kitchen) {
  let input = message.toLowerCase().trim().replace(/[.!]+$/, "")
    .replace(/(?:[.!;,]\s*|\s+)plan freely$/, "").replace(/\s+/g, " ")
    .replace(/^(?:(?:can|could|would) you )?(?:please )?/, "");
  if (kitchen) input = input.replace(/ using only (?:my|the) kitchen$/, "");
  const when = "(?: (?:for |on )?(?:today|tomorrow|\\d{4}-\\d{2}-\\d{2}))?";
  const day = new RegExp(`^(?:plan(?: (?:my|the))? meals|(?:make|create|build|generate)(?: me)?(?: a)? (?:daily )?meal plan|plan freely)${when}$`);
  if (day.test(input)) return Object.keys(slots);
  const meal = input.match(new RegExp(`^plan(?: my)? (breakfast|lunch|dinner|snack)${when}$`));
  return meal ? [meal[1]] : null;
}

function includesFood(values, text) {
  const haystack = ` ${words(text)} `;
  return values.some(value => {
    const term = words(value);
    if (!term) return false;
    return [term, `${term}s`, `${term}es`, term.replace(/s$/, "")].filter(Boolean)
      .some(form => haystack.includes(` ${form} `));
  });
}

function calculateNutrition(items) {
  return Object.fromEntries(macros.map(key => [key,
    items.reduce((sum, { entry, grams }) => sum + entry.per100g[key] * grams / 100, 0),
  ]));
}

function totals(meals) {
  return Object.fromEntries(macros.map(key => [key, meals.reduce((sum, meal) => sum + meal.nutrition[key], 0)]));
}

function inventoryForPlan(inventory) {
  if (!inventory) return null;
  const stock = new Map();
  for (const item of inventory) {
    const measure = typeof item.quantity === "string" && item.quantity.trim().match(/^(\d+(?:\.\d+)?)\s*(g|kg)$/i);
    const grams = Number.isFinite(item.weightGrams) && item.weightGrams > 0
      ? item.weightGrams : measure ? Number(measure[1]) * (measure[2].toLowerCase() === "kg" ? 1000 : 1) : 0;
    const key = words(item.name);
    if (grams > 0 && grams > (stock.get(key)?.grams ?? 0)) stock.set(key, { id: item.id, grams });
  }
  return stock;
}

function availableRecipes(slot, day, time, { banned, likes, dislikes, equipment, stock }) {
  return recipes[slot].flatMap(([name, portions, instructions, tools]) => {
    const description = [name, ...portions.map(([id]) => foods[id].name)].join(" ");
    if (includesFood(banned, description) || includesFood(dislikes, description)) return [];
    try { checkCookingEquipment(equipment, instructions, tools); }
    catch (_) { return []; }
    const ingredients = [];
    for (const [fdcId, usual, min, maximum] of portions) {
      const entry = foods[fdcId];
      const kitchenItem = stock && entry.kitchenNames.map(label => stock.get(words(label))).find(item => (item?.grams ?? 0) >= min);
      if (stock && !kitchenItem) return [];
      const max = Math.min(maximum, kitchenItem?.grams ?? Infinity);
      ingredients.push({ fdcId, unit: "g", amount: Math.min(usual, max), min, max, kitchenItem });
    }
    return [{ name, date: day, slot, time, serving: "1 serving", instructions, tools, ingredients,
      preferred: includesFood(likes, description),
      nutrition: calculateNutrition(ingredients.map(ingredient => ({ entry: foods[ingredient.fdcId], grams: ingredient.amount }))),
    }];
  });
}

function fitCandidate(meals, fixed, goals, caps) {
  const used = totals(meals), stockRemaining = new Map();
  for (const meal of meals) for (const item of meal.ingredients) {
    if (item.kitchenItem) {
      const { id, grams } = item.kitchenItem;
      stockRemaining.set(id, (stockRemaining.get(id) ?? grams) - item.amount);
    }
  }
  const adjusted = fitDayPortions({ meals, fixed, goals, caps,
    totals: Object.fromEntries(macros.map(key => [key, used[key] + fixed[key]])),
    reduced: new Set(), food: id => foods[id], calculateNutrition, canAdjust: () => true,
    stockId: (meal, index) => meal.ingredients[index].kitchenItem?.id, stockRemaining,
    portionBounds: (meal, index) => meal.ingredients[index],
  });
  const finalStock = new Map(), planned = totals(adjusted);
  if (adjusted.some(meal => meal.nutrition.calories < 25 - 1e-6 || meal.nutrition.calories > 2000 + 1e-6)) return null;
  if (macros.some(key => planned[key] + fixed[key] > caps[key] + 1e-6)) return null;
  for (const meal of adjusted) for (const item of meal.ingredients) {
    if (!item.kitchenItem) continue;
    const { id, grams } = item.kitchenItem;
    const left = (finalStock.get(id) ?? grams) - item.amount;
    if (left < -1e-6) return null;
    finalStock.set(id, left);
  }
  const gaps = macros.map(key => {
    const allowance = Math.min(goals[key], caps[key]);
    const miss = (allowance - planned[key] - fixed[key]) / goals[key];
    return miss < 0 && fixed[key] > goals[key] ? Math.max(0, planned[key]) * 6 / goals[key] : Math.max(0, miss);
  });
  return { meals: adjusted, score: gaps.reduce((sum, gap) => sum + gap, 0) + Math.max(...gaps) -
    adjusted.filter(meal => meal.preferred).length * .001 };
}

function chooseRecipes(choices, fixed, goals, caps) {
  let best = null;
  function visit(index, meals) {
    if (index === choices.length) {
      const candidate = fitCandidate(meals, fixed, goals, caps);
      if (candidate && (!best || candidate.score < best.score)) best = candidate;
      return;
    }
    for (const meal of choices[index]) visit(index + 1, [...meals, meal]);
  }
  if (choices.length) visit(0, []);
  return best?.meals ?? [];
}

function basicPlan({ day, requested, fixedRows, currentTime, workSchedule, goals, banned, likes,
  dislikes, equipment, inventory }) {
  const occupied = new Set(fixedRows.map(row => row.slot));
  const fixed = totals(fixedRows);
  if (goals.calories - fixed.calories < 25) return { status: "calorieLimit" };
  const stock = inventoryForPlan(inventory);
  const caps = Object.fromEntries(macros.map(key => [key, fixed[key] > goals[key]
    ? fixed[key] + around[key] : requested.length === 1
      ? fixed[key] + (goals[key] - fixed[key]) * (requested[0] === "snack" ? .23 : .43) : goals[key]]));
  let earliest = currentTime && fixedRows.length ? minuteOf(currentTime) : 0;
  const choices = [];
  for (const slot of requested) {
    if (occupied.has(slot)) continue;
    const minute = clockSearch[slot].find(value => value >= earliest && !conflictingShift(workSchedule, day, clock(value), slot));
    if (minute == null) continue;
    const options = availableRecipes(slot, day, clock(minute), { banned, likes, dislikes, equipment, stock });
    if (options.length) {
      choices.push(options);
      earliest = minute + 20;
    }
  }
  if (!choices.length) return { status: requested.every(slot => occupied.has(slot)) ? "alreadyPlanned" : stock ? "kitchen" : "noMatch" };
  let meals = chooseRecipes(choices, fixed, goals, caps);
  if (!meals.length && choices.length > 1 && choices.some(options => options[0].slot === "snack")) {
    meals = chooseRecipes(choices.filter(options => options[0].slot !== "snack"), fixed, goals, caps);
  }
  if (!meals.length) return { status: stock ? "kitchen" : "noMatch" };
  return { status: "ready", meals: meals.map(({ date, slot, time, name, instructions, tools, ingredients }) => ({
    date, slot, time, name, instructions, equipment: tools,
    serving: `1 serving (${Math.round(ingredients.reduce((sum, item) => sum + item.amount, 0))} g)`,
    ingredients: ingredients.map(item => ({ fdcId: item.fdcId, grams: item.amount,
      ...(item.kitchenItem ? { kitchenItemId: item.kitchenItem.id } : {}) })),
  })) };
}

module.exports = { basicPlan, planningScope };
