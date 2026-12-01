"use strict";

const { date } = require("./coach");
const macros = ["calories", "protein", "carbs", "fat"];
const slots = ["breakfast", "lunch", "dinner", "snack"];
const validTime = value => typeof value === "string" && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(value);
const bounded = (value, max) => typeof value === "string" && value.trim() && value.length <= max;

function parseMeal(row) {
  if (!row || !bounded(row.id, 200) || !bounded(row.name, 160) || !bounded(row.serving, 120) ||
      !date(row.date) || !slots.includes(row.slot) || (row.time != null && !validTime(row.time)) ||
      typeof row.planned !== "boolean" || !Number.isFinite(row.servings) || row.servings <= 0 ||
      macros.some(k => !Number.isFinite(row.nutrition?.[k]) || row.nutrition[k] < 0 || row.nutrition[k] > 100000)) {
    throw Error("invalid local meal");
  }
  const savedSource = row.savedSource;
  const source = !row.planned && savedSource && bounded(savedSource.name, 120) &&
    bounded(savedSource.url, 400) && URL.canParse(savedSource.url) &&
    new URL(savedSource.url).protocol === "https:"
    ? { name: savedSource.name, url: savedSource.url,
      ...(bounded(savedSource.brand, 100) ? { brand: savedSource.brand.trim() } : {}),
      ...(savedSource.estimated === true ? { estimated: true } : {}) }
    : null;
  return { id: row.id, name: row.name, date: row.date, slot: row.slot, time: row.time ?? null,
    planned: row.planned, serving: row.serving, servings: row.servings,
    ...(source ? { savedSource: source } : {}),
    nutrition: Object.fromEntries(macros.map(k => [k, row.nutrition[k]])) };
}

function createLocalMeals(raw) {
  if (!Array.isArray(raw) || raw.length > 300) throw Error("invalid local meal context");
  const original = new Map(raw.map(row => [row.id, parseMeal(row)]));
  if (original.size !== raw.length) throw Error("duplicate local meal");
  const working = new Map(original);
  const projected = meal => ({ ...meal,
    nutrition: Object.fromEntries(macros.map(k => [k, meal.nutrition[k] * meal.servings])) });
  return {
    list: () => [...working.values()],
    consumed: () => [...working.values()].filter(meal => !meal.planned).map(projected),
    scheduled: () => [...working.values()].map(projected),
    change(id, patch) {
      const row = working.get(id);
      if (!row) throw Error("unknown local meal");
      if (patch == null) working.delete(id);
      else {
        const next = { ...row, ...patch };
        if (patch.name != null || patch.serving != null || patch.nutrition != null) delete next.savedSource;
        working.set(id, parseMeal(next));
      }
    },
    log(id, meal, replacePlanned = false) {
      const planned = replacePlanned ? [...working.values()].filter(row => row.planned && row.date === meal.date && row.slot === meal.slot) : [];
      const prior = planned.length === 1 ? planned[0] : null;
      const entryId = prior?.id ?? id;
      working.set(entryId, parseMeal({ ...meal, id: entryId, planned: false,
        time: meal.time ?? prior?.time ?? null }));
      return working.get(entryId);
    },
    changes: () => ({
      upserts: [...working.values()].filter(row => JSON.stringify(original.get(row.id)) !== JSON.stringify(row)),
      deletes: [...original.keys()].filter(id => !working.has(id)),
    }),
  };
}

module.exports = { createLocalMeals, validTime };
