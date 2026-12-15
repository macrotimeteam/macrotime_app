"use strict";

const { createHash } = require("node:crypto");
const { validateGoals } = require("./meal_plan_preview");
const { applyPreferenceChanges } = require("./coach_preferences");
const { readFoodProfile, writeFoodProfile, foodPreferences, mergeFoodPreferences } = require("./coach_food_profile");
const { nutritionContext } = require("./coach");
const { readKitchenInventory } = require("./kitchen_inventory");
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === "object") return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]));
  return value;
}
const digest = value => createHash("sha256").update(JSON.stringify(canonical(value))).digest("hex");
const strings = value => Array.isArray(value) ? value.filter(s => typeof s === "string" && s.trim()).slice(0, 30).map(s => s.slice(0, 120)) : [];

// All paths are derived here from requireAuth's uid. No tool or caller can
// supply an owner, database path, or profile mutation. Existing Meal Log shape:
// users/{uid}/meal_logs/{date}.entries.{breakfast|lunch|dinner|snack} = foods[].
function createActionStore(getFirestore) {
  const owner = uid => getFirestore().collection("users").doc(uid);
  const preferences = uid => getFirestore().collection("ai_usage").doc(uid).collection("coach_preferences").doc("latest");
  const receipt = (uid, id) => getFirestore().collection("ai_usage").doc(uid).collection("coach_turns").doc(id);
  const accountProfile = uid => owner(uid).collection("app_data").doc(`macrotime_profile_${uid}`);
  const legacyProfile = uid => owner(uid).collection("profile").doc("food_preferences");

  async function stageFoodProfile(transaction, uid, remembered, changes) {
    const ref = accountProfile(uid);
    const { data, chunks } = await readFoodProfile(ref, transaction);
    const base = data ?? (await transaction.get(legacyProfile(uid))).data() ?? {};
    const updated = mergeFoodPreferences(base, remembered, changes);
    return () => writeFoodProfile(transaction, ref, { ...base, ...updated }, chunks);
  }

  return {
    async cached(uid, id, fingerprint) {
      const data = (await receipt(uid, id).get()).data();
      if (!data) return null;
      if (data.fingerprint !== fingerprint) throw Error("request identity conflict");
      return data.result;
    },
    async context(uid, date, { useKitchen = false, includePlanningProfile = false } = {}) {
      const user = owner(uid);
      const dates = Array.from({ length: 7 }, (_, i) => new Date(Date.parse(`${date}T12:00:00Z`) - i * 86400000).toISOString().slice(0, 10));
      const [profileDoc, goalsDoc, kitchen, coachPreferences, account, ...logs] = await Promise.all([
        legacyProfile(uid).get(),
        user.collection("profile").doc("nutrition_goals").get(),
        readKitchenInventory(user, { preferAccount: useKitchen }),
        preferences(uid).get(),
        readFoodProfile(accountProfile(uid)),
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
      const inventory = kitchen.map(({ id, name, quantity, weightGrams }) => ({
        id, name, quantity: quantity.slice(0, 100), weightGrams,
      }));
      const planningProfile = {};
      if (includePlanningProfile) {
        for (const key of ["allergies", "dietaryPreferences"]) {
          const value = account.data?.[key];
          if (value == null && account.data?.[`${key}Established`] !== true) continue;
          if (!Array.isArray(value) || value.length > 30 ||
              value.some(item => typeof item !== "string" || !item.trim() || item.length > 120)) {
            throw Error("invalid account food restrictions");
          }
          if (value.length || account.data[`${key}Established`] === true) planningProfile[key] = value;
        }
      }
      return { profile, goals, nutrition, mealHistory, coachPreferences: coachPreferences.data() ?? null,
        ...(includePlanningProfile ? { planningProfile } : {}),
        accountFoodPreferences: account.data == null ? null : Object.fromEntries(
          Object.entries(foodPreferences(account.data)).map(([type, values]) =>
            [type, values.filter(value => value.length <= 120).slice(0, 100)])),
        inventory, capabilities: { draftPlans: true, foodLogging: true, savedPlans: false } };
    },
    async migrateFoodPreferences(uid) {
      const ref = preferences(uid);
      await getFirestore().runTransaction(async transaction => {
        const previous = (await transaction.get(ref)).data();
        const { likes, dislikes } = foodPreferences(previous);
        if (!likes.length && !dislikes.length) return;
        const save = await stageFoodProfile(transaction, uid, previous, []);
        save();
        transaction.set(ref, { likes: [], dislikes: [] }, { merge: true });
      });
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
        const foodChanges = preferenceChanges.filter(change => !change.operation.endsWith("_equipment"));
        const equipmentChanges = preferenceChanges.filter(change => change.operation.endsWith("_equipment"));
        const remembered = foodPreferences(previousPreferences);
        const saveFoodProfile = foodChanges.length
          ? await stageFoodProfile(transaction, uid, remembered, foodChanges) : null;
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
        if (saveFoodProfile) saveFoodProfile();
        if (equipmentChanges.length || (saveFoodProfile && (remembered.likes.length || remembered.dislikes.length))) {
          transaction.set(preferenceRef, {
            ...(saveFoodProfile ? { likes: [], dislikes: [] } : {}),
            ...(equipmentChanges.length ? { equipment: applyPreferenceChanges(
              { equipment: previousPreferences?.equipment }, equipmentChanges).equipment } : {}),
          }, { merge: true });
        }
        // Server-only idempotency receipt: retries cannot duplicate logged food.
        transaction.set(ref, { fingerprint, result, createdAt: new Date() });
        return result;
      });
    },
  };
}
module.exports = { createActionStore, digest };
