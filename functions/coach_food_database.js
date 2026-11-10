"use strict";

// Database values are per 100 g, never values supplied by Gemini. Restrict to
// unbranded Foundation/SR records; packaged food allergy labels need review.
// https://fdc.nal.usda.gov/Foundation_Foods_Documentation/ describes the
// per-100-g basis and Atwater energy fields. Prefer specific over general.
const nutrientIds = { calories: [1008, 2048, 2047], protein: [1003], carbs: [1005], fat: [1004] };
function foodRecord(raw) {
  if (!raw || !Number.isSafeInteger(raw.fdcId) || raw.fdcId <= 0 ||
      !["Foundation", "SR Legacy"].includes(raw.dataType) ||
      typeof raw.description !== "string" || !raw.description.trim() || !Array.isArray(raw.foodNutrients)) return null;
  const macros = {};
  for (const [key, ids] of Object.entries(nutrientIds)) {
    const nutrient = ids.map(id => raw.foodNutrients.find(n => (n.nutrientId ?? n.nutrient?.id) === id)).find(Boolean);
    const value = nutrient?.value ?? nutrient?.amount;
    const unit = (nutrient?.unitName ?? nutrient?.nutrient?.unitName ?? "").toLowerCase();
    if (!Number.isFinite(value) || value < 0 || value > 1000 || unit !== (key === "calories" ? "kcal" : "g")) return null;
    macros[key] = value;
  }
  return { fdcId: raw.fdcId, name: raw.description.trim().slice(0, 120), per100g: macros, source: "USDA FoodData Central" };
}

function createFoodDatabase({ key, fetchImpl = fetch }) {
  async function read(path, params, timeoutMs) {
    const url = new URL(`https://api.nal.usda.gov/fdc/v1/${path}`);
    url.searchParams.set("api_key", key());
    for (const [name, value] of Object.entries(params)) url.searchParams.set(name, value);
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(1, Math.min(14000, timeoutMs)));
    try {
      const response = await fetchImpl(url, { signal: controller.signal });
      if (!response.ok) throw Error("database unavailable");
      return await response.json(); // The timeout includes reading the body.
    } finally { clearTimeout(timer); controller.abort(); }
  }
  return {
    async search(query, timeoutMs) {
      const data = await read("foods/search", { query, pageSize: "8", dataType: "Foundation,SR Legacy", requireAllWords: "true" }, timeoutMs);
      return (Array.isArray(data.foods) ? data.foods : []).map(foodRecord).filter(Boolean).slice(0, 5);
    },
    async get(id, timeoutMs) {
      const record = foodRecord(await read(`food/${id}`, {}, timeoutMs));
      return record?.fdcId === id ? record : null;
    },
  };
}
module.exports = { foodRecord, createFoodDatabase };
