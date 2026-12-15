"use strict";

const { foods } = require("./coach_basic_recipes");
const slots = ["breakfast", "lunch", "dinner", "snack"];
const words = text => text.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
const slotIn = text => slots.filter(slot => new RegExp("\\b" + slot + "\\b", "i").test(text));
const portion = value => {
  if (/^half$/i.test(value)) return .5;
  if (/^quarter$/i.test(value)) return .25;
  const [number, divisor = 1] = value.split("/").map(Number);
  return number / divisor;
};
const portionPattern = "half|quarter|\\d+(?:[./]\\d+)?";
const nutrition = (calories, protein, carbs, fat) => ({ calories, protein, carbs, fat });
const restaurant = "In-N-Out Burger";
const menuSource = "https://www.in-n-out.com/menu/nutrition-info/";
const menu = [
  { id: "ino-double-double", names: ["double double", "double double with onion", "double double w onion"],
    name: "Double-Double® with Onion", serving: "1 burger (287 g)", nutrition: nutrition(610, 34, 42, 34) },
  { id: "ino-animal-fries", names: ["animal fries", "animal style fries", "animal style french fries"],
    name: "Animal Style Fries", serving: "1 order (estimated)",
    // Plain fries from the official menu plus estimated cheese, spread and onion toppings.
    nutrition: nutrition(360 + 120 + 180 + 20, 6 + 7 + 1, 49 + 3 + 6 + 4, 15 + 9 + 17),
    estimated: true },
  { id: "ino-fries", names: ["fries", "french fries", "plain fries"], name: "French Fries",
    serving: "1 order (125 g)", nutrition: nutrition(360, 6, 49, 15) },
].map(({ name, estimated, ...item }) => ({
  ...item, name: restaurant + " " + name, source: { name: estimated ? "MacroTime ingredient estimate" : restaurant,
    brand: restaurant, url: menuSource, ...(estimated ? { estimated: true } : {}) },
}));

function parseReportedMeal(message) {
  const match = message.trim().match(/^(?:i|we)(?:['’]ve)?\s+(?:actually\s+|just\s+|already\s+|only\s+)*(?:ate|eaten|had|ordered)\s+(.+)/i);
  if (!match) return null;
  return match[1].split(/(?:\s+(?:for|at)\s+(?:breakfast|lunch|dinner|snack)\b|[.!?](?:\s|$)|\s+(?:can|could|please)\s+you\b)/i)[0]
    .replace(/\s+(?:at|from)\s+in[- ]n[- ]out(?: burger)?\s*$/i, "").trim();
}

function readMenuOrder(report, message = report) {
  const parts = report.split(/\s+(?:and|with|plus)\s+|\s*,\s*/i)
    .reduce((items, part) => {
      if (/^onion$/i.test(part) && items.length) items[items.length - 1] += " with onion";
      else items.push(part);
      return items;
    }, []);
  const parsed = parts.map(part => {
    const count = part.match(new RegExp("^(?:" + portionPattern + ")\\b", "i"));
    const servings = count ? portion(count[0]) : 1;
    const name = words(part.slice(count?.[0].length ?? 0))
      .replace(/^(?:(?:a|an|of|the|one|order|orders|serving|servings|in n out|in n out burger)\s+)+/, "");
    return { item: menu.find(food => food.names.includes(name)), servings };
  });
  if (!parsed.some(({ item }) => item && item.id !== "ino-fries") &&
      !/\bin[- ]n[- ]out\b/i.test(message)) return null;
  if (parsed.some(({ item, servings }) => !item || !Number.isFinite(servings) || servings <= 0 || servings > 20) ||
      new Set(parsed.map(({ item }) => item.id)).size !== parsed.length) return [];
  return parsed;
}

function loggedPortion(message, meals, day) {
  const value = message.match(new RegExp("\\b(" + portionPattern + ")\\s+(?:of\\s+(?:the\\s+)?|servings?\\s+of\\s+(?:the\\s+)?)([^?.!,]+)", "i"));
  if (!value) return null;
  const servings = portion(value[1]);
  const name = words(value[2]).split(/\b(?:for|yesterday|today|and replan|and adjust|and rebalance)\b/)[0].trim();
  if (!name || !Number.isFinite(servings) || servings <= 0 || servings > 20) return null;
  const key = menu.find(item => item.names.includes(name))?.id;
  const selectedSlots = slotIn(message);
  const matches = meals.filter(meal => !meal.planned && (!day || meal.date === day) &&
    (!selectedSlots.length || selectedSlots.includes(meal.slot)) &&
    ((" " + words(meal.name) + " ").includes(" " + name + " ") ||
      (key && menu.some(item => item.id === key && item.names.some(alias =>
        (" " + words(meal.name) + " ").includes(" " + alias + " "))))));
  return matches.length === 1 ? { meal: matches[0], servings }
    : matches.length > 1 ? { ambiguous: true } : null;
}

function mealTime(message) {
  const time = message.match(/\b(?:to|at)\s+(\d{1,2})(?::([0-5]\d))?\s*(am|pm)?\b/i);
  if (!time) return null;
  let hour = Number(time[1]);
  if (time[3]) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (/pm/i.test(time[3]) ? 12 : 0);
  } else if (hour > 23 || (hour < 13 && time[2] == null)) return null;
  return String(hour).padStart(2, "0") + ":" + (time[2] ?? "00");
}

const macroNames = { calories: "calories", protein: "protein", carbs: "carbs", fat: "fat" };
const number = value => new Intl.NumberFormat("en-US", { maximumFractionDigits: 1 }).format(value);
function macroSummary(values) {
  return Object.keys(macroNames).map(key => `${number(values[key])}${key === "calories" ? "" : " g"} ${macroNames[key]}`).join(", ");
}

const coachHelp = "I can help with meal plans, logged portions, and daily nutrition totals. Try “Plan dinner tomorrow,” “I only ate half of the animal fries,” or “How much protein is left today?” For other foods, you can look up the nutrition in Meal Log.";

function freeCoachAnswer(message, context = {}) {
  const question = (message.split(/\bMy question:\s*/i).at(-1) ?? "").trim();
  const text = words(question);
  const setup = /nutrition setup question|available choices:|current question:/i.test(message);
  if (/\b(?:remaining|left|eaten|logged|consumed|my macros|my targets|my goals)\b/.test(text) && !setup) {
    const { consumed, remaining, targets } = context;
    if (remaining && /\b(?:remaining|left)\b/.test(text)) {
      const gaps = Object.fromEntries(Object.entries(remaining).map(([key, value]) => [key, Math.max(0, value)]));
      const excess = Object.keys(macroNames).filter(key => remaining[key] < 0)
        .map(key => `${number(-remaining[key])}${key === "calories" ? "" : " g"} over your ${macroNames[key]} target`);
      return `Remaining from logged meals: ${macroSummary(gaps)}.${excess.length ? " You’re " + excess.join(", ") + "." : ""}`;
    }
    if (targets && /\b(?:targets|goals)\b/.test(text)) return `Your daily targets are ${macroSummary(targets)}.`;
    if (consumed) return `Your logged meals total ${macroSummary(consumed)}.`;
  }
  if (/\b(?:activity|sedentary|lightly active|workouts?)\b/.test(text) && setup) {
    return "Use an activity level that reflects a typical day outside workouts. Record structured workout days separately when the app asks for them.";
  }
  if (/\b(?:fat|muscle|recomp|maintain|lose|gain)\b/.test(text) && setup) {
    return "Choose Lose weight, Maintain weight, Gain weight, or Lose fat and gain muscle based on your main goal. The next screen shows how your choice affects the estimated targets.";
  }
  if (setup) return "Use the hint and choices shown with this question. You can review every answer and the calculation before saving.";
  const macro = /\bprotein\b/.test(text) ? "protein" : /\bcarb(?:s|ohydrates)?\b/.test(text) ? "carbs" :
    /\bfat\b/.test(text) ? "fat" : /\bcalories?\b/.test(text) ? "calories" : null;
  const matches = Object.values(foods).filter(item => [item.name, ...item.kitchenNames]
    .some(name => (" " + text + " ").includes(" " + words(name) + " ")));
  if (macro && matches.length === 1 && /\b(?:how much|how many|nutrition|per)\b/.test(text)) {
    const past = question.match(/\b(\d+(?:\.\d+)?)\s*(?:g|grams?)\b/i);
    const grams = past ? Number(past[1]) : 100;
    const food = matches[0];
    return `${number(food.per100g[macro] * grams / 100)} ${macro === "calories" ? "calories" : "g " + macro} in ${grams} g of ${food.name.toLowerCase()} (USDA FoodData Central).`;
  }
  return coachHelp;
}

module.exports = { coachHelp, slotIn, parseReportedMeal, readMenuOrder, loggedPortion, mealTime, freeCoachAnswer };
