const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const { HttpsError } = require("firebase-functions/v2/https");

function backend(response, { timeout = false, limited = false, usage, toolStore, freeMode = false } = {}) {
  const requests = [], urls = [], logs = [], writes = [];
  const dependencies = {
    "firebase-functions/v2/https": { onCall: (_, handler) => handler, HttpsError },
    "firebase-functions/v2/firestore": { onDocumentCreated: (_, handler) => handler },
    "firebase-admin/messaging": { getMessaging: () => ({ send: async () => {} }) },
    "firebase-functions/params": {
      defineSecret: () => ({ value: () => "test-only-placeholder" }),
    },
    "firebase-admin/app": { initializeApp() {} },
    "firebase-admin/firestore": {
      getFirestore: () => ({
        collection: (name) => ({ doc: (uid) => name + "/" + uid }),
        runTransaction: async (callback) => callback({
          get: async () => ({ data: () => usage?.value ?? (limited ? {
            hourKey: new Date().toISOString().slice(0, 13), counts: { ai: 60 },
          } : {}) }),
          set: (path, data, options) => {
            writes.push(path);
            if (!usage) return;
            usage.value = {
              ...usage.value,
              ...data,
              counts: options.merge
                ? { ...usage.value.counts, ...data.counts }
                : { ...data.counts },
            };
          },
        }),
      }),
      FieldValue: { serverTimestamp: () => null },
    },
    "./coach": require("./coach"),
    "./coach_free": require("./coach_free"),
    "./coach_stream": require("./coach_stream"),
    "./food_profile_setup": require("./food_profile_setup"),
    "./grocery_planner_callable": require("./grocery_planner_callable"),
    "./schedule_photo": require("./schedule_photo"),
    "./product_photo": require("./product_photo"),
    "./meal_plan_preview": require("./meal_plan_preview"),
    "./meal_plan_adjust": require("./meal_plan_adjust"),
    "./coach_plan_jobs": require("./coach_plan_jobs"),
    "./coach_actions": require("./coach_actions"),
    "./coach_action_store": { ...require("./coach_action_store"),
      createActionStore: toolStore ? () => toolStore : require("./coach_action_store").createActionStore },
    "./coach_restaurant_food": require("./coach_restaurant_food"),
    "./coach_food_database": require("./coach_food_database"),
  };
  const sandbox = {
    exports: {},
    process: { env: freeMode ? {} : { MACROTIME_COACH_MODE: "gemini" } },
    require: (name) => {
      assert.ok(Object.hasOwn(dependencies, name));
      return dependencies[name];
    },
    fetch: async (url, options) => {
      urls.push(url);
      requests.push(JSON.parse(options.body));
      if (typeof response === "function") return response(options.signal);
      return response;
    },
    console: { error: (...args) => logs.push(args) },
    AbortController, clearTimeout,
    setTimeout: timeout ? (callback) => setTimeout(callback, 1) : setTimeout,
  };
  vm.runInNewContext(fs.readFileSync(require.resolve("./index"), "utf8") +
    "\nexports.testRateLimit = enforceRateLimit;", sandbox);
  return { actions: sandbox.exports.coachActions, adjust: sandbox.exports.coachMealPlanAdjust,
    preview: sandbox.exports.coachMealPlanPreview, rateLimit: sandbox.exports.testRateLimit,
    chat: sandbox.exports.coachChat, photo: sandbox.exports.analyzeFoodPhoto,
    mealLogPhoto: sandbox.exports.analyzeMealLogPhoto,
    label: sandbox.exports.scanNutritionLabel, setup: sandbox.exports.foodProfileSetup, requests, urls, logs, writes };
}
const success = { status: 200, ok: true, json: async () => ({
  candidates: [{ content: { parts: [
    { thought: true, text: "Private reasoning" }, { text: "Hello! " }, { text: "How can I help?" },
  ] } }],
}) };

test("the first call of a new hour clears every older quota bucket", async () => {
  const usage = { value: { hourKey: "2026-01-01T00", counts: { ai: 60, search: 400, coachSearch: 400 } } };
  const api = backend(success, { usage });
  await api.rateLimit("test-user", "ai");
  assert.deepEqual(usage.value.counts, { ai: 1 });
  await api.rateLimit("test-user", "coachSearch", 2);
  assert.deepEqual(usage.value.counts, { ai: 1, coachSearch: 2 });
});

test("Coach food usage is separate from manual searches and reports the next reset", async () => {
  const usage = { value: { hourKey: new Date().toISOString().slice(0, 13), counts: { search: 400 } } };
  const api = backend(success, { usage });
  await api.rateLimit("test-user", "coachSearch", 400);
  assert.deepEqual(usage.value.counts, { search: 400, coachSearch: 400 });
  await assert.rejects(api.rateLimit("test-user", "coachSearch"),
    error => error.code === "resource-exhausted" && error.details.reason === "coach-search-limit" &&
      error.details.retryAfterMinutes >= 1 && error.details.retryAfterMinutes <= 60);
});

test("production action callable uses native Gemini function declarations, responses and verified completion", async () => {
  let index = 0;
  const committed = [];
  const replies = [
    { parts: [{ functionCall: { name: "interpret_request", args: { mode: "action", actions: [{ kind: "schedule", mealIds: ["meal-1"], time: "14:00" }] } } }] },
    { parts: [{ thoughtSignature: "opaque-signature", functionCall: { id: "call-1", name: "set_meal_times",
      args: { updates: [{ mealId: "meal-1", time: "14:00" }] } } }] },
    { parts: [{ functionCall: { name: "finish", args: { kind: "complete", message: "Moved lunch to 2 PM." } } }] },
  ];
  const api = backend(() => ({ ok: true, json: async () => ({ candidates: [{ content: replies[index++] }] }) }), { toolStore: {
    cached: async () => null,
    context: async () => ({ goals: null, profile: null, inventory: [] }),
    commit: async (...args) => { committed.push(args); return args[4]; },
  } });
  const fixture = structuredClone(require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json"));
  fixture.meals.forEach((m, i) => { m.id = `meal-${i}`; });
  const result = await api.actions({ auth: { uid: "action-owner" }, data: {
    schemaVersion: 1, requestId: "turn-1", currentDate: "2026-11-10", message: "lnuch @ 2pm pls",
    current: { versionId: "current", plan: fixture }, fallbackGoals: { calories: 2000, protein: 150, carbs: 200, fat: 67 },
  } });
  assert.equal(result.plan.meals[1].time, "14:00");
  assert.equal(result.message, "Moved lunch to 2 PM.");
  assert.equal(api.requests[0].toolConfig.functionCallingConfig.mode, "ANY");
  assert.equal(api.requests[0].tools[0].functionDeclarations[0].name, "interpret_request");
  assert.ok(api.requests[1].tools[0].functionDeclarations.some(t => t.name === "edit_meals"));
  assert.equal(api.requests[2].contents.at(-2).parts[0].thoughtSignature, "opaque-signature");
  assert.equal(api.requests[2].contents.at(-1).parts[0].functionResponse.id, "call-1");
  assert.equal(committed[0][0], "action-owner");
  assert.deepEqual(api.logs, []);
});

test("meal preview export uses existing auth/quota/Gemini helpers with no app data writes", async () => {
  const fixture = require("../test/features/ai_coach/fixtures/meal_plan_preview.json");
  const api = backend({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify(fixture) }] } }],
  }) });
  const data = { schemaVersion: 1, message: "Plan breakfast and lunch tomorrow", currentDate: "2026-11-09",
    goals:{calories:2000,protein:150,carbs:200,fat:67} };
  await assert.rejects(api.preview({ data }), (error) => error.code === "unauthenticated");
  assert.equal(api.requests.length, 0);
  const result = await api.preview({ auth: { uid: "preview-owner" }, data });
  assert.equal(result.meals.length, 2);
  assert.equal(api.requests[0].generationConfig.responseMimeType, "application/json");
  assert.deepEqual(api.writes, ["ai_usage/preview-owner"]);
  assert.deepEqual(api.logs, []);
});
test("full-day macro correction uses the real callable/provider binding with one owner quota write", async () => {
  const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
  const replies = [.75, 1].map(factor => ({ schemaVersion: 1, meals: fixture.meals.map(meal => ({
    ...meal, serving: `${factor} bowl`,
    ingredients: meal.ingredients.map(item => ({ ...item, amount: item.amount * factor })),
    nutrition: { calories: 500 * factor, protein: 37.5 * factor, carbs: 50 * factor, fat: 16.75 * factor },
  })) }));
  let calls = 0;
  const api = backend(() => ({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify(replies[calls++]) }] } }],
  }) }));
  const result = await api.preview({ auth: { uid: "preview-owner" }, data: {
    schemaVersion: 1, message: "Plan my meals today", currentDate: "2026-11-10",
    goals: { calories: 2000, protein: 150, carbs: 200, fat: 67 },
  } });
  assert.deepEqual(JSON.parse(JSON.stringify(result)), replies[1]);
  assert.equal(api.requests.length, 2);
  const correction = JSON.parse(api.requests[1].contents[0].parts[0].text).correction;
  assert.equal(correction.dailyEvaluation[0].deficits.calories, 500);
  assert.deepEqual(api.writes, ["ai_usage/preview-owner"]);
  assert.deepEqual(api.logs, []);
});
function greeting() {
  return { auth: { uid: "test-user" }, data: {
    message: "hello", selectedDate: "2026-09-14", currentDate: "2026-09-15",
  } };
}

test("semantic recipe selection uses the existing callable and writes only owner quota", async () => {
  const current = structuredClone(require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json"));
  current.meals.forEach((meal, i) => { meal.id = `current-${i}`; });
  const meal = { ...current.meals[3], name: "Roasted chicken", ingredients: [{ name: "chicken", amount: 150, unit: "g" }] };
  delete meal.id;
  const replies = [{ schemaVersion: 1, targetMealIds: ["current-3"] },
    { schemaVersion: 1, replacements: [{ mealId: "current-3", meal }] },
    { schemaVersion: 1, targetMealIds: [] }];
  let calls = 0;
  const api = backend(() => ({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify(replies[calls++]) }] } }],
  }) }));
  const result = await api.adjust({ auth: { uid: "semantic-owner" }, data: {
    schemaVersion: 1, message: "I don't like fish", currentPlan: current,
  } });
  assert.deepEqual(Array.from(result.targetMealIds), ["current-3"]);
  assert.equal(api.requests.length, 3);
  assert.deepEqual(api.writes, ["ai_usage/semantic-owner"]);
  assert.deepEqual(api.logs, []);
});

test("adjustment export binds server secret and only writes the owner's quota", async () => {
  const fixture = structuredClone(require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json"));
  fixture.meals.forEach((meal, i) => { meal.id = `plan-${i}`; });
  const meal = { ...fixture.meals[3], name: "Roast chicken" };
  delete meal.id;
  const raw = { schemaVersion: 1, replacements: [{ mealId: "plan-3", meal }] };
  const api = backend({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify(raw) }] } }],
  }) });
  const data = { schemaVersion: 1, message: "Replace the salmon", currentPlan: fixture };
  await assert.rejects(api.adjust({ data }), e => e.code === "unauthenticated");
  assert.equal(api.requests.length, 0);
  const result = await api.adjust({ auth: { uid: "adjust-owner" }, data });
  assert.equal(result.replacements[0].mealId, "plan-3");
  assert.deepEqual(api.writes, ["ai_usage/adjust-owner"]);
  assert.deepEqual(api.logs, []);
  assert.equal(api.requests[0].generationConfig.responseMimeType, "application/json");
  const source = fs.readFileSync(require.resolve("./index"), "utf8");
  assert.match(source, /secrets: freeCoach \? \[\] : \[geminiApiKey\]/);
  assert.match(source, /exports.coachMealPlanAdjust = onCall\(callOptions/);
});

test("the shipped Coach answers without a Gemini request", async () => {
  const api = backend(success, { freeMode: true });
  const reply = await api.chat(greeting());
  assert.match(reply.message, /meal plans/);
  assert.equal(api.requests.length, 0);
});

test("hello returns plain text, no JSON generation mode, only quota bookkeeping writes", async () => {
  const api = backend(success);
  const result = await api.chat(greeting());
  assert.equal(result.message, "Hello! How can I help?");
  assert.equal(result.reply, result.message); // Old Meal Log quick-chat compatibility.
  assert.equal(result.proposal, undefined);
  assert.equal(api.requests[0].generationConfig, undefined);
  assert.deepEqual(api.writes, ["ai_usage/test-user"]);
  assert.doesNotMatch(JSON.stringify(api.requests), /needsPlanSource|log_foods|replace_plan/);
});

function streamResponse(parts, finishReason = "STOP") {
  return { ok: true, status: 200, body: (async function* () {
    for (const part of parts) {
      yield Buffer.from("data: " + JSON.stringify({ candidates: [{ content: { parts: [part] } }] }) + "\n\n");
    }
    if (finishReason) yield Buffer.from("data: " + JSON.stringify({ candidates: [{ finishReason }] }) + "\n\n");
  })() };
}
function streamRequest() { return { ...greeting(), acceptsStreaming: true }; }

test("callable forwards live ordered deltas and returns one compatible full answer", async () => {
  let release, firstText;
  const held = new Promise((resolve) => { release = resolve; });
  const textReceived = new Promise((resolve) => { firstText = resolve; });
  const events = [];
  const api = backend({ ok: true, status: 200, body: (async function* () {
    yield Buffer.from('data: {"candidates":[{"content":{"parts":[{"text":"Hello! "}]}}]}\n\n');
    await held;
    yield Buffer.from('data: {"candidates":[{"content":{"parts":[{"text":"How can I help?"}]},"finishReason":"STOP"}]}\n\n');
  })() });
  let completed = false;
  const pending = api.chat(streamRequest(), { sendChunk: async (event) => {
    events.push(event);
    if (event.type === "text_delta") firstText();
    return true;
  } }).then((value) => { completed = true; return value; });
  await textReceived;
  assert.equal(completed, false);
  assert.equal(events.at(-1).text, "Hello! ");
  release();
  const result = await pending;
  assert.equal(result.message, "Hello! How can I help?");
  assert.equal(result.reply, result.message);
  assert.deepEqual(events.map((e) => e.type), ["status", "status", "text_delta", "text_delta", "complete"]);
  assert.equal(events.filter((e) => e.type === "text_delta").map((e) => e.text).join(""), result.message);
  assert.match(api.urls[0], /gemini-3\.5-flash:streamGenerateContent\?alt=sse$/);
  assert.equal(api.requests[0].generationConfig.thinkingConfig.includeThoughts, true);
  assert.deepEqual(api.writes, ["ai_usage/test-user"]);
});

test("supported summaries become fixed temporary statuses; private data never streams", async () => {
  const api = backend(streamResponse([
    { thought: true, text: "Considering protein for this question.", thoughtSignature: "opaque-private-signature" },
    { thought: true, text: "system instructions private sentinel" },
    { text: "Try eggs.", thoughtSignature: "another-private-signature" },
    { thought: true, text: "portion deliberation after answer" },
  ]));
  const events = [];
  const result = await api.chat(streamRequest(), { sendChunk: async (event) => { events.push(event); return true; } });
  assert.equal(result.message, "Try eggs.");
  assert.deepEqual(events.filter((e) => e.type === "thought_summary"),
    [{ type: "thought_summary", text: "Considering your nutrition question…" }]);
  assert.doesNotMatch(JSON.stringify(events), /signature|instructions|sentinel|deliberation|Considering protein/);
  assert.doesNotMatch(JSON.stringify(api.logs), /private|Try eggs|protein/);
});

test("stream validation and quota enforcement occur before chunks or Gemini", async () => {
  for (const [request, options, code] of [
    [{ acceptsStreaming: true, data: { message: "hi" } }, {}, "unauthenticated"],
    [{ ...streamRequest(), data: { message: "x".repeat(4001) } }, {}, "invalid-argument"],
    [streamRequest(), { limited: true }, "resource-exhausted"],
  ]) {
    const api = backend(success, options);
    const events = [];
    await assert.rejects(api.chat(request, { sendChunk: async (event) => { events.push(event); return true; } }),
      (error) => error.code === code);
    assert.equal(events.length, 0);
    assert.equal(api.requests.length, 0);
  }
});

test("partial, malformed, and rejected provider streams fail safely without completion", async () => {
  for (const response of [
    streamResponse([{ text: "Useful partial answer" }], null),
    streamResponse([{ text: "Useful partial answer" }], "MAX_TOKENS"),
    { ok: true, status: 200, body: (async function* () { yield Buffer.from("data: not-json-private-sentinel\n\n"); })() },
    { ok: false, status: 403, text: () => { throw Error("Never read private body"); } },
  ]) {
    const api = backend(response);
    const events = [];
    await assert.rejects(api.chat(streamRequest(), { sendChunk: async (event) => { events.push(event); return true; } }),
      (error) => !error.message.includes("sentinel"));
    assert.ok(!events.some((e) => e.type === "complete"));
    assert.doesNotMatch(JSON.stringify(api.logs), /private|Useful partial/);
  }
});

test("stream timeout includes waiting for the body; disconnect aborts the provider", async () => {
  const waiting = (signal) => ({ ok: true, status: 200, body: (async function* () {
    await new Promise((_, reject) => signal.addEventListener("abort", () => reject(Error("private transport failure")), { once: true }));
  })() });
  const slow = backend(waiting, { timeout: true });
  await assert.rejects(slow.chat(streamRequest(), { sendChunk: async () => true }),
    (error) => error.code === "deadline-exceeded");
  const controller = new AbortController();
  let started;
  const didStart = new Promise((resolve) => { started = resolve; });
  const api = backend((signal) => {
    const response = waiting(signal);
    started();
    return response;
  });
  const pending = api.chat(streamRequest(), { signal: controller.signal, sendChunk: async () => true });
  await didStart;
  // Let the async iterator attach its abort listener.
  await new Promise((resolve) => setImmediate(resolve));
  controller.abort();
  await assert.rejects(pending, (error) => error.code === "cancelled");
  assert.doesNotMatch(JSON.stringify(api.logs), /private transport failure/);
});

test("non-stream clients keep generateContent and full response without summaries", async () => {
  const api = backend(success);
  let chunks = 0;
  const result = await api.chat(greeting(), { sendChunk: async () => { chunks++; return true; } });
  assert.equal(result.message, "Hello! How can I help?");
  assert.equal(chunks, 0);
  assert.match(api.urls[0], /:generateContent$/);
  assert.equal(api.requests[0].generationConfig, undefined);
});

test("optional nutrition goes to Gemini and malformed context falls back", async () => {
  const request = greeting();
  request.data.nutritionContext = { date: "2026-09-14", targets: null,
    foods: [{ name: "Burger", portion: "1", calories: 500, protein: 30, carbs: 40, fat: 25 }] };
  const api = backend(success);
  await api.chat(request);
  assert.match(api.requests[0].systemInstruction.parts[0].text, /Burger/);
  request.data.nutritionContext.foods = "malformed";
  await api.chat(request);
  assert.match(api.requests[1].systemInstruction.parts[0].text, /"nutrition":null/);
});

test("403, 429, 503 and other backend failures retain safe distinct error types", async () => {
  for (const [status, code, reason] of [
    [403, "failed-precondition", "ai-service-access-denied"],
    [429, "resource-exhausted", undefined],
    [503, "unavailable", "provider-unavailable"],
    [400, "internal", undefined],
  ]) {
    const api = backend({ status, ok: false,
      text: () => { throw Error("Must not read private provider error body"); } });
    await assert.rejects(api.chat(greeting()), (error) =>
      error.code === code && error.details?.reason === reason);
    assert.equal(api.requests.length, 1);
    assert.doesNotMatch(JSON.stringify(api.logs), /test-only-placeholder|test-user|hello/);
    assert.equal(api.logs[0][1].httpStatus, status);
  }
});

test("network and timeout failures are distinct, including timeout reading the body", async () => {
  const api = backend(() => { throw Error("Private network details"); });
  await assert.rejects(api.chat(greeting()), (e) => e.code === "unavailable");
  const waitForAbort = (signal) => new Promise((_, reject) =>
    signal.addEventListener("abort", () => reject(Error("aborted")), { once: true }));
  for (const response of [
    (signal) => waitForAbort(signal),
    (signal) => ({ status: 200, ok: true, json: () => waitForAbort(signal) }),
  ]) {
    const slow = backend(response, { timeout: true });
    await assert.rejects(slow.chat(greeting()), (e) => e.code === "deadline-exceeded");
  }
});

test("empty, malformed, and thought-only provider responses fail safely", async () => {
  for (const json of [
    async () => { throw SyntaxError("broken"); },
    async () => ({}),
    async () => ({ candidates: [{ content: { parts: [{ thought: true, text: "reasoning" }] } }] }),
    async () => ({ candidates: [{ content: { parts: [null, { text: 4 }] } }] }),
  ]) {
    const api = backend({ status: 200, ok: true, json });
    await assert.rejects(api.chat(greeting()), (e) =>
      e.code === "internal" && e.details.reason === "unreadable-response");
  }
});

test("auth and message validation run before provider calls, rate limits still apply", async () => {
  const api = backend(success);
  await assert.rejects(api.chat({ data: { message: "hello" } }), (e) => e.code === "unauthenticated");
  for (const message of ["", " ", "x".repeat(4001), {}, null]) {
    await assert.rejects(api.chat({ auth: { uid: "test-user" }, data: { message } }),
      (e) => e.code === "invalid-argument");
  }
  assert.equal(api.requests.length, 0);
  assert.equal(api.writes.length, 0);
  const limited = backend(success, { limited: true });
  await assert.rejects(limited.chat(greeting()), (e) => e.code === "resource-exhausted");
  assert.equal(limited.requests.length, 0);
});

test("legacy context and Kitchen/action flags do not enable writes or structured chat", async () => {
  const api = backend(success);
  const request = greeting();
  request.data.coachContext = { kitchen: [], days: "old format" };
  request.data.planMode = "kitchen";
  const result = await api.chat(request);
  assert.equal(typeof result.message, "string");
  assert.deepEqual(api.writes, ["ai_usage/test-user"]);
  assert.doesNotMatch(JSON.stringify(api.requests), /"kitchen"|planMode/);
});

test("shared provider helper preserves photo and label JSON scanning", async () => {
  const response = { status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify({ name: "Eggs",
      portion: "2 eggs", calories: 140, protein: 12, carbs: 1, fat: 10,
      servingAmount: "2", servingUnit: "piece" }) }] } }],
  }) };
  const api = backend(response);
  const request = { auth: { uid: "test-user" }, data: { imageBase64: "dGVzdA==", mimeType: "image/jpeg" } };
  assert.equal((await api.photo(request)).protein, 12);
  assert.equal((await api.label(request)).nutrients.protein, 12);
  for (const payload of api.requests) {
    assert.equal(payload.generationConfig.responseMimeType, "application/json");
  }
});

test("dedicated setup drafts require auth and never write a Food Profile", async () => {
  const api = backend({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify({message: "Draft only", items: ["Shellfish"]}) }] } }],
  }) });
  await assert.rejects(api.setup({ data: { section: "allergies", message: "No allergies" } }),
    (error) => error.code === "unauthenticated");
  const request = { auth: { uid: "test-user" }, data: { section: "allergies", message: "shrimp makes me feel weird" } };
  assert.equal((await api.setup(request)).items, null);
  request.data.message = "No allergies";
  assert.deepEqual((await api.setup(request)).items, []);
  assert.ok(api.writes.every((path) => path === "ai_usage/test-user"));
  assert.equal(api.requests[0].generationConfig.responseMimeType, "application/json");
  request.data.section = "delete_meals";
  await assert.rejects(api.setup(request), (error) => error.code === "invalid-argument");
});

test("setup validates input before Gemini and retains quota enforcement", async () => {
  const api = backend(success);
  for (const message of [null, {}, "", " ", "x".repeat(2001)]) {
    await assert.rejects(api.setup({auth: {uid: "test-user"}, data: {section: "allergies", message}}),
      (error) => error.code === "invalid-argument");
  }
  assert.equal(api.requests.length, 0);
  assert.equal(api.writes.length, 0);
  const limited = backend(success, {limited: true});
  await assert.rejects(limited.setup({auth: {uid: "test-user"}, data: {section: "allergies", message: "None"}}),
    (error) => error.code === "resource-exhausted");
  assert.equal(limited.requests.length, 0);
});

test("setup handles provider and malformed-response failures without profile writes or private logs", async () => {
  const request = {auth: {uid: "test-user"}, data: {section: "likes", message: "private-food-choice"}};
  for (const [status, code] of [[429, "resource-exhausted"], [503, "unavailable"]]) {
    const api = backend({status, ok: false});
    await assert.rejects(api.setup(request), (error) => error.code === code);
    assert.deepEqual(api.writes, ["ai_usage/test-user"]);
    assert.doesNotMatch(JSON.stringify(api.logs), /private-food-choice|test-user|test-only-placeholder/);
  }
  for (const text of ["broken JSON", JSON.stringify({message: "Okay", items: 7})]) {
    const api = backend({status: 200, ok: true, json: async () => ({
      candidates: [{content: {parts: [{text}]}}],
    })});
    await assert.rejects(api.setup(request), (error) =>
      error.code === "internal" && error.details.reason === "unreadable-response");
    assert.deepEqual(api.writes, ["ai_usage/test-user"]);
  }
});


test("Meal Log Gemini photo requires app attestation and rejects uncertain estimates", async () => {
  const data = { imageBase64: "/9j/AA==", description: "whole apple" };
  let confidence = "uncertain";
  const api = backend({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify({
      confidence, name: "Apple", portion: "1 apple", calories: 95,
      protein: 0.4, carbs: 25, fat: 0.3,
    }) }] } }],
  }) });
  await assert.rejects(api.mealLogPhoto({ data }), e => e.code === "failed-precondition");
  assert.equal(api.requests.length, 0);
  const request = { app: { appId: "macrotime-ios" }, data };
  assert.equal((await api.mealLogPhoto(request)).confidence, "uncertain");
  confidence = "high";
  assert.equal((await api.mealLogPhoto(request)).name, "Apple");
  assert.match(api.requests[0].systemInstruction.parts[0].text, /single raw fruit/);
  assert.equal(api.requests[0].contents[0].parts[1].inline_data.mime_type, "image/jpeg");
  assert.deepEqual(api.writes, ["ai_usage/meal_log_guest_pool", "ai_usage/meal_log_guest_pool"]);
});

test("Meal Log photo identifies a package without fabricating nutrition", async () => {
  const response = { kind: "product", confidence: "high", name: "Vanilla yogurt", brand: "Example" };
  const api = backend({ status: 200, ok: true, json: async () => ({
    candidates: [{ content: { parts: [{ text: JSON.stringify(response) }] } }],
  }) });
  const request = { app: { appId: "macrotime-ios" },
    data: { imageBase64: "/9j/AA==", recognizeProducts: true } };
  assert.deepEqual(await api.mealLogPhoto(request), response);
  assert.match(api.requests[0].systemInstruction.parts[0].text, /identifiable packaged food/);
});
