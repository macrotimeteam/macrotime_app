"use strict";

const { createHash } = require("node:crypto");
const { validateGoals } = require("./meal_plan_preview");
const { applyPreferenceChanges } = require("./coach_preferences");
const { nutritionContext } = require("./coach");
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === "object") return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]));
  return value;
}
const digest = value => createHash("sha256").update(JSON.stringify(canonical(value))).digest("hex");
const strings = value => Array.isArray(value) ? value.filter(s => typeof s === "string" && s.trim()).slice(0, 30).map(s => s.slice(0, 120)) : [];

// All paths are derived here from requireAuth's uid. No tool or caller can
// supply an owner, database path, or profile mutation. Coach preferences use a
// private server document. Existing Meal Log shape:
// users/{uid}/meal_logs/{date}.entries.{breakfast|lunch|dinner|snack} = foods[].
function createActionStore(getFirestore) {
  const owner = uid => getFirestore().collection("users").doc(uid);
  const preferences = uid => getFirestore().collection("ai_usage").doc(uid).collection("coach_preferences").doc("latest");
  const receipt = (uid, id) => getFirestore().collection("ai_usage").doc(uid).collection("coach_turns").doc(id);
  return {
    async cached(uid, id, fingerprint) {
      const data = (await receipt(uid, id).get()).data();
      if (!data) return null;
      if (data.fingerprint !== fingerprint) throw Error("request identity conflict");
      return data.result;
    },
    async context(uid, date) {
      const user = owner(uid);
      const dates = Array.from({ length: 7 }, (_, i) => new Date(Date.parse(`${date}T12:00:00Z`) - i * 86400000).toISOString().slice(0, 10));
      const [profileDoc, goalsDoc, kitchen, coachPreferences, ...logs] = await Promise.all([
        user.collection("profile").doc("food_preferences").get(),
        user.collection("profile").doc("nutrition_goals").get(),
        user.collection("kitchen").limit(201).get(),
        preferences(uid).get(),
        ...dates.map(day => user.collection("meal_logs").doc(day).get()),
      ]);
      const raw = profileDoc.data();
      if (raw && ((raw.allergiesEstablished === true && !Array.isArray(raw.allergies)) ||
          (raw.dietaryPreferencesEstablished === true && !Array.isArray(raw.dietaryPreferences)))) throw Error("incomplete safety profile");
      const profile = raw ? { allergiesEstablished: raw.allergiesEstablished === true,
        dietaryPreferencesEstablished: raw.dietaryPreferencesEstablished === true,
        ...Object.fromEntries(["allergies", "dietaryPreferences", "likes", "dislikes", "medicalConstraints"].map(k => [k, strings(raw[k])])) } : null;
      // Invalid established safety data must not silently become 'no allergies'.
      if (raw && ["allergies", "dietaryPreferences", "medicalConstraints"].some(k => raw[k] != null &&
          (!Array.isArray(raw[k]) || raw[k].length > 30 || raw[k].some(s => typeof s !== "string" || !s.trim() || s.length > 120)))) throw Error("invalid safety profile");
      let goals = null;
      try { goals = validateGoals(goalsDoc.data()); } catch (_) { /* Missing targets are explicitly marked. */ }
      const entries = logs[0].data()?.entries;
      const foods = entries && typeof entries === "object" ? Object.values(entries).filter(Array.isArray).flat().slice(0, 100) : [];
      const nutrition = nutritionContext({ date, foods, targets: goals }, date);
      const mealHistory = logs.map((log, i) => {
        const entries = log.data()?.entries;
        const foods = entries && typeof entries === "object" ? Object.values(entries).filter(Array.isArray).flat().slice(-20) : [];
        return { date: dates[i], foods: foods.map(food => ({ name: String(food?.name ?? "").slice(0, 200),
          portion: String(food?.portion ?? "").slice(0, 120),
          ...Object.fromEntries(["calories", "protein", "carbs", "fat"].filter(k => Number.isFinite(food?.[k]) && food[k] >= 0 && food[k] <= 100000).map(k => [k, food[k]])) })) };
      });
      if (kitchen.docs.length > 200) throw Error("Kitchen inventory exceeds planning limit");
      return { profile, goals, nutrition, mealHistory, coachPreferences: coachPreferences.data() ?? null, inventory: kitchen.docs.map(d => {
        const item = d.data();
        return { id: d.id, name: String(item.name ?? "").slice(0, 200),
          quantity: String(item.quantity ?? "").slice(0, 100),
          weightGrams: Number.isFinite(item.weightGrams) && item.weightGrams > 0 && item.weightGrams <= 1000000
            ? item.weightGrams : null };
      }).filter(item => item.name), capabilities: { draftPlans: true, foodLogging: true, savedPlans: false } };
    },
    async commit(uid, id, fingerprint, logs, result, preferenceChanges = []) {
      if (!logs.length && !preferenceChanges.length) return result; // Draft/chat turns do not persist private data.
      const db = getFirestore(), ref = receipt(uid, id);
      return db.runTransaction(async transaction => {
        const previous = (await transaction.get(ref)).data();
        if (previous) {
          if (previous.fingerprint !== fingerprint) throw Error("request identity conflict");
          return previous.result;
        }
        const dates = [...new Set(logs.map(log => log.date))];
        const preferenceRef = preferenceChanges.length ? preferences(uid) : null;
        const previousPreferences = preferenceRef ? (await transaction.get(preferenceRef)).data() : null;
        const docs = await Promise.all(dates.map(date => transaction.get(owner(uid).collection("meal_logs").doc(date))));
        dates.forEach((date, i) => {
          const entries = { ...(docs[i].data()?.entries ?? {}) };
          for (const log of logs.filter(item => item.date === date)) {
            const existing = entries[log.slot] ?? [];
            if (!Array.isArray(existing) || existing.length + logs.length > 100) throw Error("meal log capacity");
            entries[log.slot] = [...existing, { id: `coach-${id}-${log.index}`, name: log.food.name,
              portion: `${log.grams} g`, period: log.slot, ...log.nutrition,
              source: "USDA FoodData Central", fdcId: log.food.fdcId, grams: log.grams }];
          }
          transaction.set(owner(uid).collection("meal_logs").doc(date), { entries }, { merge: true });
        });
        if (preferenceRef) transaction.set(preferenceRef, applyPreferenceChanges(previousPreferences, preferenceChanges));
        // Server-only idempotency receipt: retries cannot duplicate logged food.
        transaction.set(ref, { fingerprint, result, createdAt: new Date() });
        return result;
      });
    },
  };
}
module.exports = { createActionStore, digest };
