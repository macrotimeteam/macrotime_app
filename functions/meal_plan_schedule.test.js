const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { isScheduleAdjustment, parseMealTime, parseMealScheduleEvent, resolveSchedule, validateTimeUpdates } = require("./meal_plan_schedule");
const { createMealPlanAdjust, selectTargets, validateReplacements } = require("./meal_plan_adjust");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
const cases = require("../test/features/ai_coach/fixtures/meal_schedule_cases.json");
const plan = () => ({ ...structuredClone(fixture), meals: fixture.meals.map((m,i) => ({ id: `meal-${i}`, ...structuredClone(m) })) });
const clarify = (text, meals) => selectTargets("Make it healthier", meals, text);
const resolution = (message, clarification) => resolveSchedule(message, plan().meals, clarification, clarify);
const patch = () => ({ schemaVersion: 1, timeUpdates: [{ mealId: "meal-2", time: "17:30" }, { mealId: "meal-3", time: "20:15" }] });
function backend({ result = patch(), limited = false, providerError } = {}) {
  const quotas = [], calls = [];
  const handler = createMealPlanAdjust({ HttpsError,
    requireAuth: r => { if (!r.auth) throw new HttpsError("unauthenticated", "Sign in"); return r.auth.uid; },
    enforceRateLimit: async (...args) => { quotas.push(args); if (limited) throw new HttpsError("resource-exhausted", "Quota"); },
    callGemini: async data => { calls.push(data); if (providerError) throw providerError; return typeof result === "string" ? result : JSON.stringify(result); },
    parseJsonObject: JSON.parse,
  });
  return { handler, quotas, calls };
}
function request(message = "I workout at 7pm", clarification) {
  return { auth: { uid:"owner" }, data: { schemaVersion:1, kind:"schedule", message, currentPlan:plan(),
    ...(clarification == null ? {} : { clarification }) } };
}
for (const [input, expected] of cases.times) test(`shared clock parsing: ${input}`, () => assert.equal(parseMealTime(input), expected));
for (const entry of cases.events) test(`shared event parsing: ${entry.message}/${entry.meridiem}`, () =>
  assert.deepEqual(parseMealScheduleEvent(entry.message, entry.meridiem), entry.event));
for (const entry of cases.requests) test(`shared schedule resolution: ${entry.message}/${entry.clarification}`, () => {
  assert.equal(isScheduleAdjustment(entry.message),true);
  const resolved = resolution(entry.message, entry.clarification);
  if (entry.question) assert.ok(resolved.question);
  else {
    assert.equal(resolved.question,undefined);
    assert.deepEqual(resolved.targets.map(m => m.slot),entry.slots);
    assert.equal(resolved.time,entry.time || null); assert.equal(resolved.eventTime,entry.eventTime || null);
    if (entry.times) assert.deepEqual(Object.fromEntries(resolved.targets.map(meal => [meal.slot, resolved.times[meal.id]])), entry.times);
  }
});
for (const message of cases.chat) test(`not scheduling: ${message}`, () => assert.equal(isScheduleAdjustment(message),false));
test("explicit dinner time is deterministic with no provider/recipe generation", async () => {
  const api = backend(); const input = request("Move dinner to 8 PM"), before = structuredClone(input);
  assert.deepEqual(await api.handler(input), { schemaVersion:1,timeUpdates:[{mealId:"meal-3",time:"20:00"}] });
  assert.deepEqual(api.calls,[]); assert.deepEqual(api.quotas,[["owner","ai"]]);
  assert.deepEqual(input,before);
});
for (const [message, clarification] of [
  ["My lunch break isn’t until 2 pm"],
  ["My lunch break isn't until 2", "PM"],
  ["My break isn't until 2 pm", "lunch obviously"],
  ["My break isn't until 2 pm", "chicken breast"],
]) test(`lunch-break edit returns only lunch at 14:00: ${message}/${clarification}`, async () => {
  const api = backend(), input = request(message, clarification), before = structuredClone(input);
  assert.deepEqual(await api.handler(input), {
    schemaVersion: 1, timeUpdates: [{ mealId: "meal-1", time: "14:00" }],
  });
  assert.deepEqual(api.calls, []);
  assert.deepEqual(input, before);
});
test("workout provider sees only target IDs/slots/dates/times, never recipe data or private app data", async () => {
  const api = backend(); const input = request(), before = structuredClone(input);
  assert.deepEqual(await api.handler(input),patch()); assert.deepEqual(input,before);
  assert.equal(api.calls[0].jsonResponse,true);
  const sent = JSON.parse(api.calls[0].parts[0].text);
  assert.equal(sent.eventTime,"19:00");
  assert.deepEqual(sent.targetMeals.map(m => m.id),["meal-2","meal-3"]);
  for (const meal of sent.targetMeals) assert.deepEqual(Object.keys(meal).sort(),["date","id","slot","time"]);
  assert.doesNotMatch(JSON.stringify(sent),/ingredients|nutrition|instructions|profile|kitchen|meal_log/i);
  assert.match(api.calls[0].systemInstruction,/Never generate recipes/);
  assert.deepEqual(api.quotas,[["owner","ai"]]);
});
test("ambiguous clock requires clarification before quota/provider", async () => {
  const api = backend();
  await assert.rejects(api.handler(request("Move dinner to 8")),e => e.code === "invalid-argument");
  assert.deepEqual(api.calls,[]); assert.deepEqual(api.quotas,[]);
  const result = await api.handler(request("Move dinner to 8","PM"));
  assert.equal(result.timeUpdates[0].time,"20:00");
});
test("normal nutrition questions cannot enter schedule backend", async () => {
  const api = backend();
  await assert.rejects(api.handler(request("What should I eat before a workout?")),e => e.code === "invalid-argument");
  assert.deepEqual(api.calls,[]);
});
test("schedule still requires authentication", async () => {
  const api = backend(), input = request(); delete input.auth;
  await assert.rejects(api.handler(input),e => e.code === "unauthenticated");
  assert.deepEqual(api.calls,[]); assert.deepEqual(api.quotas,[]);
});
test("quota applies to deterministic schedule edits too", async () => {
  const api = backend({limited:true});
  await assert.rejects(api.handler(request("Move dinner to 8pm")),e => e.code === "resource-exhausted");
  assert.deepEqual(api.calls,[]);
});
test("provider permission failures keep their permanent error classification", async () => {
  const api = backend({providerError:new HttpsError("permission-denied","Unavailable")});
  await assert.rejects(api.handler(request()),e => e.code === "permission-denied");
});
const invalid = {
  version: r => { r.schemaVersion=2; },
  empty: r => { r.timeUpdates=[]; },
  unknown: r => { r.timeUpdates[0].mealId="unknown"; },
  unrelated: r => { r.timeUpdates[0].mealId="meal-0"; },
  duplicate: r => { r.timeUpdates[1].mealId=r.timeUpdates[0].mealId; },
  incomplete: r => { r.timeUpdates.pop(); },
  excessive: r => { r.timeUpdates=Array(13).fill(r.timeUpdates[0]); },
  invalidHour: r => { r.timeUpdates[0].time="24:00"; },
  invalidMinute: r => { r.timeUpdates[0].time="17:60"; },
  notHHmm: r => { r.timeUpdates[0].time="5pm"; },
  numericTime: r => { r.timeUpdates[0].time=1730; },
  recipeField: r => { r.timeUpdates[0].name="Another meal"; },
  macros: r => { r.timeUpdates[0].nutrition={calories:1}; },
  date: r => { r.timeUpdates[0].date="2026-11-11"; },
  rootField: r => { r.meals=[]; },
  mixed: r => { r.replacements=[]; },
  oversized: r => { r.extra="x".repeat(128001); },
  snackAfterWorkout: r => { r.timeUpdates[0].time="20:30"; },
  dinnerBeforeWorkout: r => { r.timeUpdates[1].time="18:30"; },
};
for (const [label, mutate] of Object.entries(invalid)) test(`rejects ${label} schedule response`, async () => {
  const result=patch(); mutate(result);
  await assert.rejects(backend({result}).handler(request()),e => e.code === "internal");
});
test("malformed JSON and recipe-only responses fail schedule validation", async () => {
  for (const result of ["not json",{schemaVersion:1,replacements:[]}]) {
    await assert.rejects(backend({result}).handler(request()),e => e.code === "internal");
  }
});
test("content validator rejects a mixed schedule response", () => {
  const current=plan().meals;
  assert.throws(() => validateReplacements({schemaVersion:1,replacements:[{mealId:"meal-3",meal:current[3]}],timeUpdates:[]},[current[3]],current));
});
test("incorrect operation kind cannot regenerate recipes for a time edit", async () => {
  const api=backend(), input=request("Make breakfast 08:30"); delete input.data.kind;
  await assert.rejects(api.handler(input),e => e.code === "invalid-argument"); assert.deepEqual(api.calls,[]);
});
test("relative times must obey earlier/later/before/after", () => {
  for (const [message, clarification, time] of [
    ["Shift breakfast earlier",undefined,"09:00"],
    ["Move dinner later",undefined,"17:00"],
    ["Can dinner be after my workout?","7pm","18:00"],
  ]) {
    const resolved=resolution(message,clarification);
    assert.throws(() => validateTimeUpdates({schemaVersion:1,timeUpdates:[{mealId:resolved.targets[0].id,time}]},resolved));
  }
});
