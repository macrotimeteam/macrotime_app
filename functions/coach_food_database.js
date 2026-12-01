"use strict";

// Database values are per 100 g, never values supplied by Gemini. Restrict to
// unbranded Foundation/SR records; packaged food allergy labels need review.
// https://fdc.nal.usda.gov/Foundation_Foods_Documentation/ describes the
// per-100-g basis and Atwater energy fields. Prefer specific over general.
const nutrientIds = { calories: [1008, 2048, 2047], protein: [1003], carbs: [1005], fat: [1004] };
// USDA FoodData Central nutrient IDs; amounts are per 100 g. Missing fields
// remain absent, including when one ingredient lacks a measurement.
// https://www.ars.usda.gov/ARSUserFiles/80400530/pdf/fndds/2021_2023_FNDDS_Doc.pdf
const optionalIds = {
  saturatedFat: [1258, "g"], transFat: [1257, "g"], cholesterol: [1253, "mg"],
  sodium: [1093, "mg"], fiber: [1079, "g"], totalSugars: [[2000, 1063], "g"],
  addedSugars: [1235, "g"], vitaminD: [1114, "mcg"], calcium: [1087, "mg"],
  iron: [1089, "mg"], potassium: [1092, "mg"],
};
function foodRecord(raw, allowedTypes = ["Foundation", "SR Legacy"]) {
  if (!raw || !Number.isSafeInteger(raw.fdcId) || raw.fdcId <= 0 ||
      !allowedTypes.includes(raw.dataType) ||
      typeof raw.description !== "string" || !raw.description.trim() || !Array.isArray(raw.foodNutrients)) return null;
  const macros = {};
  for (const [key, ids] of Object.entries(nutrientIds)) {
    const nutrient = ids.map(id => raw.foodNutrients.find(n => (n.nutrientId ?? n.nutrient?.id) === id)).find(Boolean);
    const value = nutrient?.value ?? nutrient?.amount;
    const unit = (nutrient?.unitName ?? nutrient?.nutrient?.unitName ?? "").toLowerCase();
    if (!Number.isFinite(value) || value < 0 || value > 1000 || unit !== (key === "calories" ? "kcal" : "g")) return null;
    macros[key] = value;
  }
  for (const [key, [id, expectedUnit]] of Object.entries(optionalIds)) {
    const ids = Array.isArray(id) ? id : [id];
    const nutrient = ids.map(code => raw.foodNutrients.find(n =>
      (n.nutrientId ?? n.nutrient?.id) === code)).find(Boolean);
    const value = nutrient?.value ?? nutrient?.amount;
    const unit = (nutrient?.unitName ?? nutrient?.nutrient?.unitName ?? "").toLowerCase()
      .replace(/[µμ]g/g, "mcg");
    if (Number.isFinite(value) && value >= 0 && value <= 100000 && unit === expectedUnit)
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
      return (Array.isArray(data.foods) ? data.foods : []).map(raw => foodRecord(raw)).filter(Boolean).slice(0, 5);
    },
    async searchRestaurant(brand, item, timeoutMs) {
      const tokens = value => String(value ?? "").toLowerCase().match(/[a-z0-9]+/g) ?? [];
      const brandTokens = tokens(brand), itemTokens = tokens(item);
      if (!brandTokens.length || !itemTokens.length) return [];
      const data = await read("foods/search", { query: `${brand} ${item}`, pageSize: "16", dataType: "Branded", requireAllWords: "true" }, timeoutMs);
      return (Array.isArray(data.foods) ? data.foods : []).flatMap(raw => {
        const entry = foodRecord(raw, ["Branded"]);
        if (!entry) return [];
        const brandName = raw.brandName || raw.brandOwner;
        const knownBrand = new Set(tokens(`${raw.brandOwner ?? ""} ${raw.brandName ?? ""}`));
        const title = new Set(tokens(raw.description));
        const grams = raw.servingSize;
        if (typeof brandName !== "string" || !brandTokens.every(word => knownBrand.has(word)) ||
            !itemTokens.every(word => title.has(word)) || !Number.isFinite(grams) || grams <= 0 || grams > 1500 ||
            String(raw.servingSizeUnit).toLowerCase() !== "g") return [];
        return [{ id: `fdc-restaurant-${entry.fdcId}`, name: `${brandName} ${entry.name}`.slice(0, 160),
          serving: `1 published serving (${grams} g)`,
          source: { name: "USDA FoodData Central", url: `https://fdc.nal.usda.gov/food-details/${entry.fdcId}/nutrients` },
          nutrition: Object.fromEntries(Object.entries(entry.per100g).map(([k, value]) => [k, value * grams / 100])) }];
      }).slice(0, 5);
    },
    async get(id, timeoutMs) {
      const record = foodRecord(await read(`food/${id}`, {}, timeoutMs));
      return record?.fdcId === id ? record : null;
    },
  };
}
module.exports = { foodRecord, createFoodDatabase };
