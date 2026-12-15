"use strict";

const solver = require("javascript-lp-solver");

const nutrients = ["calories", "protein", "carbs", "fat"];
const epsilon = 1e-6;

// Ingredients whose steps spell out a quantity must keep that quantity.
// Temperatures and cooking times do not bind ingredient amounts.
function hasMeasuredSteps(steps) {
  for (const step of steps) {
    const measures = step.matchAll(/(?:\b\d+(?:[.,/]\d+)?|[¼½¾⅓⅔⅛])\s*([a-z]+)\b/gi);
    for (const [, unit] of measures) {
      if (!/^(?:degrees?|[fc]|h|hrs?|hours?|m|min(?:ute)?s?|s|sec(?:ond)?s?)$/i.test(unit)) return true;
    }
  }
  return false;
}

function fitDayPortions({ meals, totals, fixed, goals, caps, reduced, food, calculateNutrition, canAdjust,
  stockId = () => null, stockRemaining = new Map(), portionBounds }) {
  const constraints = {}, variables = {}, portions = [];
  function addVariable(name, cost, coefficients) {
    variables[name] = { cost, ...coefficients };
  }
  for (const key of nutrients) {
    constraints[`cap-${key}`] = { max: (caps[key] - totals[key]) / goals[key] };
    if (!reduced.has(key)) {
      constraints[`target-${key}`] = { min: (goals[key] - totals[key]) / goals[key] };
      constraints[`worst-${key}`] = { min: 0 };
      addVariable(`gap-${key}`, 1, { [`target-${key}`]: 1, [`worst-${key}`]: -1 });
    }
    constraints[`excess-${key}`] = { min: (totals[key] - Math.max(goals[key], fixed[key])) / goals[key] };
    addVariable(`spill-${key}`, 6, { [`excess-${key}`]: 1 });
  }
  addVariable("worst-gap", 1, Object.fromEntries(
    nutrients.filter(key => !reduced.has(key)).map(key => [`worst-${key}`, 1])));

  for (const [mealIndex, meal] of meals.entries()) {
    if (!canAdjust(meal) || hasMeasuredSteps(meal.instructions)) continue;
    const foods = meal.ingredients.map(item => item.unit === "g" && food(item.fdcId));
    if (!foods.length || foods.some(entry => !entry)) continue;
    const grams = meal.ingredients.reduce((sum, item) => sum + item.amount, 0);
    const servingWeight = meal.serving.match(/\b(\d+(?:\.\d+)?)\s*(g|grams?)\b/i);
    if (servingWeight && Math.abs(Number(servingWeight[1]) - grams) > 1) continue;
    const mealLimit = `meal-${mealIndex}`;
    constraints[mealLimit] = { min: (25 - meal.nutrition.calories) / 2000, max: (2000 - meal.nutrition.calories) / 2000 };

    for (const [index, item] of meal.ingredients.entries()) {
      if (!canAdjust(meal, index)) continue;
      const id = stockId(meal, index);
      const stock = `stock-${id}`;
      if (stockRemaining.has(id)) constraints[stock] = { max: stockRemaining.get(id) };
      const perGram = foods[index].per100g;
      const range = portionBounds?.(meal, index) ?? {
        min: Math.max(1, item.amount * .85), max: Math.min(1500, item.amount * 1.15),
      };
      const bounds = { add: range.max - item.amount, remove: item.amount - range.min };
      const variablesForPortion = {};
      for (const [direction, bound] of Object.entries(bounds)) {
        if (bound <= epsilon) continue;
        const name = `portion-${mealIndex}-${index}-${direction}`;
        const delta = direction === "add" ? bound : -bound;
        const coefficients = { [name]: 1, [mealLimit]: perGram.calories * delta / 200000 };
        if (stockRemaining.has(id)) coefficients[stock] = delta;
        for (const key of nutrients) {
          const amount = perGram[key] * delta / (100 * goals[key]);
          coefficients[`cap-${key}`] = amount;
          coefficients[`excess-${key}`] = -amount;
          if (!reduced.has(key)) coefficients[`target-${key}`] = amount;
        }
        constraints[name] = { max: 1 };
        // Prefer keeping the original recipe if two portions fit equally well.
        addVariable(name, .00001 * Math.abs(delta) / item.amount, coefficients);
        variablesForPortion[name] = delta;
      }
      portions.push({ mealIndex, index, foods, servingWeight, variablesForPortion });
    }
  }
  if (!portions.length) return meals;
  const solution = solver.Solve({ optimize: "cost", opType: "min", constraints, variables }, 1e-9);
  if (!solution.feasible || !solution.bounded) return meals;
  const updates = new Map();
  for (const { mealIndex, index, foods, servingWeight, variablesForPortion } of portions) {
    const delta = Object.entries(variablesForPortion)
      .reduce((sum, [name, weight]) => sum + (solution[name] ?? 0) * weight, 0);
    if (Math.abs(delta) <= epsilon) continue;
    const original = meals[mealIndex];
    if (!updates.has(mealIndex)) updates.set(mealIndex, { foods, servingWeight, ingredients: [...original.ingredients] });
    const item = original.ingredients[index];
    updates.get(mealIndex).ingredients[index] = {
      ...item, amount: Math.min(1500, Math.max(1, item.amount + delta)),
    };
  }
  if (!updates.size) return meals;
  return meals.map((meal, index) => {
    const update = updates.get(index);
    if (!update) return meal;
    const { ingredients, foods, servingWeight } = update;
    const serving = servingWeight ? meal.serving.replace(servingWeight[0],
      `${Math.round(ingredients.reduce((sum, item) => sum + item.amount, 0))} g`) : meal.serving;
    const nutrition = calculateNutrition(ingredients.map((item, i) => ({ entry: foods[i], grams: item.amount })));
    return { ...meal, serving, ingredients, nutrition };
  });
}

module.exports = { fitDayPortions };
