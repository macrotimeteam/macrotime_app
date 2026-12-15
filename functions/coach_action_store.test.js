const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const { createActionStore, digest } = require("./coach_action_store");
function database(initial = {}) {
  const values = new Map(Object.entries(initial)), reads = [], writes = [];
  const snap = path => ({ data: () => structuredClone(values.get(path)) });
  const collection = path => ({
    doc: id => ({ path: `${path}/${id}`, collection: name => collection(`${path}/${id}/${name}`),
      get: async () => { reads.push(`${path}/${id}`); return snap(`${path}/${id}`); } }),
    limit: limit => ({ get: async () => {
      reads.push(path);
      return { docs: [...values].filter(([key]) => key.startsWith(`${path}/`) && key.split('/').length === path.split('/').length + 1)
        .slice(0, limit).map(([key, value]) => ({ id: key.split('/').at(-1), data: () => structuredClone(value) })) };
    } }),
  });
  const db = { collection,
    runTransaction: async callback => {
      const pending = [];
      const result = await callback({ get: async ref => { reads.push(ref.path); return snap(ref.path); },
        set: (ref, value, options) => pending.push([ref.path, structuredClone(value), options]),
        delete: ref => pending.push([ref.path, null]) });
      for (const [path, value, options] of pending) {
        if (value === null) values.delete(path);
        else values.set(path, options?.merge ? { ...values.get(path), ...value } : value);
        writes.push(path);
      }
      return result;
    } };
  return { db, values, reads, writes, store: createActionStore(() => db) };
}
const food = { fdcId: 1, name: "Chicken" }, nutrition = { calories: 165, protein: 31, carbs: 0, fat: 3.6 };
const log = () => ({ index: 0, food, nutrition, grams: 100, date: "2026-11-10", slot: "lunch" });
const accountProfile = "users/owner/app_data/macrotime_profile_owner";
const profileChunk = `${accountProfile}/chunks/0`;

function savedFoodProfile(api) {
  const header = api.values.get(accountProfile);
  const part = api.values.get(profileChunk);
  assert.equal(header.chunks, 1);
  assert.equal(part.revision, header.revision);
  return JSON.parse(part.value);
}
test("owner context reads exactly that user's profile/goals/inventory/log, never demo or other owners", async () => {
  const api = database({
    'users/owner/profile/food_preferences': { allergies: ['peanut'], dietaryPreferences: [], likes: ['rice'], dislikes: [], allergiesEstablished: true },
    'users/owner/profile/nutrition_goals': { calories: 2000, protein: 150, carbs: 200, fat: 67 },
    'users/owner/kitchen/one': { name: 'rice', quantity: '2 bags', weightGrams: 450 },
    'ai_usage/owner/coach_preferences/latest': { likes: ['Blueberries'], dislikes: [], equipment: ['Rice cooker'] },
    'ai_usage/victim/coach_preferences/latest': { likes: ['PRIVATE'] },
    'users/victim/profile/food_preferences': { allergies: ['PRIVATE'] },
    'users/victim/meal_logs/2026-11-10': { entries: { lunch: [{ name: 'PRIVATE' }] } },
    'users/owner/meal_logs/2026-11-10': { entries: { lunch: [{ name: 'Chicken', portion: '100 g', ...nutrition }] } },
  });
  const context = await api.store.context('owner', '2026-11-10');
  assert.deepEqual(context.profile.allergies, ['peanut']);
  assert.equal(context.goals.calories, 2000); assert.equal(context.nutrition.consumed.protein, 31);
  assert.equal(context.inventory[0].name, 'rice');
  assert.equal(context.inventory[0].weightGrams, 450);
  assert.deepEqual(context.coachPreferences.equipment, ['Rice cooker']);
  assert.ok(api.reads.every(path => path.startsWith('users/owner/') || path === 'ai_usage/owner/coach_preferences/latest'));
  assert.doesNotMatch(JSON.stringify(context), /PRIVATE/);
});
test("malformed safety profile fails closed instead of dropping an allergy", async () => {
  const api = database({ 'users/owner/profile/food_preferences': { allergies: 'peanut' } });
  await assert.rejects(api.store.context('owner', '2026-11-10'));
});
test("basic planning reads the latest account allergy and diet choices without extending AI context", async () => {
  const api = database({
    [accountProfile]: { revision: "current", chunks: 1 },
    [profileChunk]: { revision: "current", value: JSON.stringify({ allergies: ["milk"],
      allergiesEstablished: true, dietaryPreferences: [], dietaryPreferencesEstablished: true }) },
    "users/owner/profile/food_preferences": { allergies: ["peanut"], dietaryPreferences: ["vegan"] },
  });
  const context = await api.store.context("owner", "2026-11-10", { includePlanningProfile: true });
  assert.deepEqual(context.planningProfile, { allergies: ["milk"], dietaryPreferences: [] });
  assert.equal((await api.store.context("owner", "2026-11-10")).planningProfile, undefined);
});
test("Kitchen planning uses only the authenticated account's saved inventory", async () => {
  const header = { revision: "current", chunks: 1 };
  const item = { id: "rice", name: "Rice", unit: "kilograms", quantity: .5 };
  const part = { revision: "current", value: JSON.stringify({ version: 1, items: [item] }) };
  const api = database({
    "users/owner/app_data/kitchen": header,
    "users/owner/app_data/kitchen/chunks/0": part,
    "users/other/app_data/kitchen": header,
    "users/other/app_data/kitchen/chunks/0": { ...part, value: "PRIVATE" },
  });
  const context = await api.store.context("owner", "2026-11-10", { useKitchen: true });
  assert.deepEqual(context.inventory, [
    { id: "rice", name: "Rice", quantity: "0.5 kg", weightGrams: 500 },
  ]);
  assert.ok(api.reads.every(path => !path.startsWith("users/other/")));
});
test("logging and receipt commit atomically, preserve existing entries, and retries do not duplicate", async () => {
  const api = database({ 'users/owner/meal_logs/2026-11-10': { entries: { breakfast: [{ name: 'Oats' }], lunch: [{ name: 'Salad' }] } } });
  const result = { message: 'Logged chicken', planChanged: false };
  assert.deepEqual(await api.store.commit('owner', 'turn-1', 'fingerprint', [log()], result), result);
  const saved = api.values.get('users/owner/meal_logs/2026-11-10');
  assert.deepEqual(saved.entries.breakfast, [{ name: 'Oats' }]);
  assert.equal(saved.entries.lunch.length, 2);
  assert.deepEqual(saved.entries.lunch[1], { id: 'coach-turn-1-0', name: 'Chicken', portion: '100 g', period: 'lunch', ...nutrition,
    source: 'USDA FoodData Central', fdcId: 1, grams: 100 });
  await api.store.commit('owner', 'turn-1', 'fingerprint', [log()], result);
  assert.equal(api.values.get('users/owner/meal_logs/2026-11-10').entries.lunch.length, 2);
  assert.deepEqual(await api.store.cached('owner', 'turn-1', 'fingerprint'), result);
  assert.ok(api.writes.every(path => path.startsWith('users/owner/') || path.startsWith('ai_usage/owner/')));
  assert.equal(await api.store.cached('victim', 'turn-1', 'fingerprint'), null);
  await assert.rejects(api.store.cached('owner', 'turn-1', 'changed-request'));
});
test("failed multi-date transaction leaves every log and receipt unchanged", async () => {
  const api = database({ 'users/owner/meal_logs/2026-11-11': { entries: { lunch: {} } } });
  const before = structuredClone([...api.values]);
  await assert.rejects(api.store.commit('owner', 'turn-1', 'fingerprint', [log(), { ...log(), index: 1, date: '2026-11-11' }], {}));
  assert.deepEqual([...api.values], before); assert.deepEqual(api.writes, []);
});
test("draft/chat turns write neither logs nor idempotency documents", async () => {
  const api = database(); await api.store.commit('owner', 'turn', 'digest', [], { message: 'hello' });
  assert.deepEqual(api.writes, []);
});
test("action request receipts explicitly deny all direct client access", () => {
  const rules = fs.readFileSync(require.resolve('../firestore.rules'), 'utf8');
  assert.match(rules, /match \/coach_turns\/\{requestId\}\s*\{\s*allow read, write: if false;/);
  assert.match(rules, /match \/\{document=\*\*\}\s*\{\s*allow read, write: if false;/);
});
test("request fingerprint binds all arguments, not just the id", () => {
  assert.notEqual(digest({ message: 'log', grams: 100 }), digest({ message: 'log', grams: 200 }));
});

test("preference updates persist across turns, replace conflicting food preferences and retry once", async () => {
  const api = database();
  const changes = [{ operation: "like", items: ["Eggplant"] }, { operation: "add_equipment", items: ["Air fryer"] }];
  const result = { message: "Saved your preferences." };
  await api.store.commit("owner", "first", "digest", [], result, changes);
  await api.store.commit("owner", "second", "digest", [], result, [
    { operation: "dislike", items: ["eggplant"] }, { operation: "add_equipment", items: ["Rice cooker"] },
  ]);
  await api.store.commit("owner", "first", "digest", [], result, changes);
  const context = await api.store.context("owner", "2026-11-10");
  assert.deepEqual(savedFoodProfile(api), { likes: [], dislikes: ["eggplant"] });
  assert.deepEqual(context.accountFoodPreferences, { likes: [], dislikes: ["eggplant"] });
  assert.deepEqual(context.coachPreferences.equipment, ["Air fryer", "Rice cooker"]);
  assert.equal((await api.store.context("other", "2026-11-10")).coachPreferences, null);
});

test("Profile imports food Coach already remembered once and preserves existing settings", async () => {
  const coachPath = "ai_usage/owner/coach_preferences/latest";
  const existing = { allergiesEstablished: true, allergies: ["Peanut"],
    dietaryPreferencesEstablished: true, dietaryPreferences: ["Dairy-free"],
    likes: ["Oats", "Salmon"], dislikes: ["Mushrooms"] };
  const api = database({
    [accountProfile]: { revision: "initial", chunks: 1 },
    [profileChunk]: { revision: "initial", value: JSON.stringify(existing) },
    [coachPath]: { likes: [], dislikes: ["salmon"], equipment: ["Rice cooker"] },
  });
  await api.store.migrateFoodPreferences("owner");
  assert.deepEqual(savedFoodProfile(api), {
    ...existing, likes: ["Oats"], dislikes: ["Mushrooms", "salmon"],
  });
  assert.deepEqual(api.values.get(coachPath), { likes: [], dislikes: [], equipment: ["Rice cooker"] });
  const previousWrites = api.writes.length;
  await api.store.migrateFoodPreferences("owner");
  assert.equal(api.writes.length, previousWrites);

  await api.store.commit("owner", "forget", "digest", [], {}, [
    { operation: "forget_food", items: ["Salmon"] },
  ]);
  assert.deepEqual(savedFoodProfile(api).dislikes, ["Mushrooms"]);
});
