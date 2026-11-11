"use strict";

// Ratios of the supplied goals, never a second definition of default goals.
// Full-day free planning: every macro on every date MUST be 98–102%.
// No broad fallback, protein exception, or display rounding affects acceptance.
const preferred = { calories: [.98, 1.02], protein: [.98, 1.02], carbs: [.98, 1.02], fat: [.98, 1.02] };
const keys = Object.keys(preferred);
const normalized = message => message.toLowerCase().replace(/[^a-z0-9\s]/g, " ").replace(/\s+/g, " ").trim();

function isKitchenOnlyRequest(message) {
  const text = normalized(message);
  return /\bkitchen only\b|\bonly (?:use |using |from )?(?:my |the )?kitchen\b|\buse (?:my |the )?kitchen ingredients only\b/.test(text);
}

// Decide scope from the user's request, not the provider's meal count. A poor
// full-day result cannot escape checking by returning just one or two meals.
function isCompleteDayRequest(message) {
  const text = normalized(message);
  if (/\b(?:full|whole|entire|complete) day\b|\ball day\b|\bdaily meal plan\b|\bday of meals\b/.test(text)) return true;
  const slots = ["breakfast", "lunch", "dinner", "snack"].filter(slot => new RegExp(`\\b${slot}s?\\b`).test(text));
  if (["breakfast", "lunch", "dinner"].every(slot => slots.includes(slot))) return true;
  if (!/\b(?:only|just)\b/.test(text) &&
      /\b(?:plan (?:my |the )?meals|meal plans?)\b.*\b(?:today|tomorrow|days?)\b/.test(text)) return true;
  if (slots.length) return false;
  if (/\b(?:one|two|1|2) meals?\b/.test(text)) return false;
  return /\bmeal plans?\b|\bplan (?:my |the )?meals\b|\bmeals for\b|\b(?:three|four|five|3|4|5) meals\b|^plan freely$/.test(text);
}

// Call only after validatePlan. Group missing dates under the request's date;
// never combine two different dates or use a provider-supplied aggregate.
function calculatePlanTotals(plan, currentDate) {
  const dates = new Map();
  for (const meal of plan.meals) {
    const day = meal.date ?? currentDate;
    if (!dates.has(day)) dates.set(day, Object.fromEntries(keys.map(key => [key, 0])));
    const totals = dates.get(day);
    for (const key of keys) totals[key] += meal.nutrition[key];
  }
  return [...dates].map(([date, totals]) => ({ date, totals }));
}

function evaluatePlanAgainstGoals(plan, goals, currentDate) {
  const errors = [];
  const days = calculatePlanTotals(plan, currentDate).map(({ date, totals }) => {
    const within = limits => keys.every(key => {
      const ratio = totals[key] / goals[key], [min, max] = limits[key];
      return ratio >= min && ratio <= max;
    });
    const differences = Object.fromEntries(keys.map(key => [key, goals[key] - totals[key]]));
    for (const key of keys) errors.push(Math.abs(totals[key] / goals[key] - 1));
    return { date, totals, differences,
      deficits: Object.fromEntries(keys.map(key => [key, Math.max(0, differences[key])])),
      excesses: Object.fromEntries(keys.map(key => [key, Math.max(0, -differences[key])])),
      withinTolerance: within(preferred) };
  });
  return { days, withinTolerance: days.every(day => day.withinTolerance),
    // Penalize the worst miss as well as average error across ALL dates/macros.
    score: Math.max(...errors) + errors.reduce((sum, error) => sum + error, 0) / errors.length };
}

// A correction must retain all dates. An unchanged food/portion must retain
// its macros, even if another meal in the same date has actually changed.
function validCorrection(previous, next, currentDate) {
  const group = plan => new Map(calculatePlanTotals(plan, currentDate).map(({ date }) =>
    [date, plan.meals.filter(meal => (meal.date ?? currentDate) === date)]));
  const before = group(previous), after = group(next);
  if (before.size !== after.size || [...before.keys()].some(date => !after.has(date))) return false;
  for (const [date, meals] of before) {
    const food = ({ slot, serving, ingredients }) => JSON.stringify({ slot, serving, ingredients });
    for (const changed of after.get(date)) {
      const sameFood = meals.filter(meal => food(meal) === food(changed));
      if (sameFood.length && !sameFood.some(meal => keys.every(key =>
        meal.nutrition[key] === changed.nutrition[key]))) return false;
    }
  }
  return true;
}

module.exports = { preferred, isKitchenOnlyRequest, isCompleteDayRequest,
  calculatePlanTotals, evaluatePlanAgainstGoals, validCorrection };
