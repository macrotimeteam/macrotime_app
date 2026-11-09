const test = require("node:test");
const assert = require("node:assert/strict");
const coach = require("./coach");
const food = { name: "Burger", portion: "1 burger", calories: 500,
  protein: 30, carbs: 40, fat: 25 };
const context = () => ({ date: "2026-09-14",
  targets: { calories: 400, protein: 100, carbs: 200, fat: 60 }, foods: [food] });

test("quantitative nutrition answers lead with the requested value before portion and context", () => {
  assert.match(coach.systemInstruction, /quantitative nutrition questions, put the requested numerical value\s+and nutrient FIRST, then the portion\/serving basis, then optional context/);
  assert.match(coach.systemInstruction, /Lead with the number, not a long serving-size description/);
  assert.match(coach.systemInstruction, /Usually 1-3 short lines or paragraphs/);
  assert.match(coach.systemInstruction, /respect any portion the user specifies/);
  assert.match(coach.systemInstruction, /cooked versus raw/);
  assert.match(coach.systemInstruction, /For calories,\s+carbs, or fiber/);
});

test("Coach requests the shortest useful answer and short simple-question targets", () => {
  assert.match(coach.systemInstruction, /concise by default/);
  assert.match(coach.systemInstruction, /minimum text needed to answer usefully/);
  assert.match(coach.systemInstruction, /direct answer first/);
  assert.match(coach.systemInstruction, /simple instruction questions, prefer one short\s+direct-answer line plus at most 3 short numbered steps or bullets/);
  assert.match(coach.systemInstruction, /Omit steps\s+when the direct answer is enough/);
  assert.match(coach.systemInstruction, /20-50 words/);
  assert.match(coach.systemInstruction, /Very simple factual answers can be shorter\s+than 20 words/);
  assert.match(coach.systemInstruction, /moderate questions, aim for 40-80 words/);
  assert.match(coach.systemInstruction, /not hard limits/);
  assert.match(coach.systemInstruction, /preserve necessary safety and technical information/);
});

test("Coach instructions prefer short lists and selective readable bold", () => {
  assert.match(coach.systemInstruction, /prefer short numbered steps or bullets/);
  assert.match(coach.systemInstruction, /bold emphasis sparingly/);
  assert.match(coach.systemInstruction, /temperature, ingredient, or conclusion/);
  assert.match(coach.systemInstruction, /Avoid excessive headings, nested bullets/);
  assert.match(coach.systemInstruction, /Markdown clutter, repeated summaries/);
});

test("Coach personalizes only when context is relevant to the question", () => {
  assert.match(coach.systemInstruction, /personalized context only when it materially improves the answer/);
  assert.match(coach.systemInstruction, /do not\s+mention macro targets, logged foods, Kitchen, or Food Profile merely because/);
  assert.match(coach.systemInstruction, /Do not add macro commentary unless directly\s+relevant to the request/);
  assert.match(coach.systemInstruction, /If context is absent, answer normally without inventing targets/);
});

test("Coach does not routinely end with unnecessary follow-up questions", () => {
  assert.match(coach.systemInstruction, /Do not routinely end with a question/);
  assert.match(coach.systemInstruction, /at most one\s+short follow-up only when clarification is necessary to answer correctly/);
});

test("Coach stops after answering without unsolicited rationale or extras", () => {
  assert.match(coach.systemInstruction, /Stop when the question is answered/);
  assert.match(coach.systemInstruction, /Do not add unsolicited rationale/);
  assert.match(coach.systemInstruction, /"why this works" explanation, extra tips, unrelated alternatives/);
  assert.match(coach.systemInstruction, /background\s+information, or a closing summary/);
  assert.match(coach.systemInstruction, /rationale only when necessary to answer correctly or when the user asks/);
});

test("Coach allows explicit detail without rewriting the user's request", () => {
  assert.match(coach.systemInstruction, /longer explanations only when the user explicitly asks for detail/);
  assert.match(coach.systemInstruction, /reasoning, teaching, a full breakdown, or step-by-step depth/);
  for (const question of ["What is a good protein source?", "Explain protein synthesis in detail"]) {
    assert.equal(coach.contents(question, []).at(-1).parts[0].text, question);
  }
});

test("plain conversation includes prior turns, excludes invalid roles and greeting", () => {
  const contents = coach.contents("Dinner?", [
    { role: "assistant", text: "Welcome UI greeting" },
    { role: "user", text: "I ate a burger" },
    { role: "assistant", text: "Okay" },
    { role: "system", text: "Internal error" },
  ]);
  assert.deepEqual(contents.map((turn) => turn.parts[0].text),
    ["I ate a burger", "Okay", "Dinner?"]);
});
test("history caps turns, text per turn, and total characters", () => {
  const turns = coach.contents("hello", Array.from({ length: 100 },
    (_, i) => ({ role: i % 2 ? "assistant" : "user", text: "x".repeat(5000) })));
  assert.ok(turns.length <= 21);
  assert.ok(turns.flatMap((turn) => turn.parts).reduce((n, p) => n + p.text.length, 0) <= 16005);
  assert.deepEqual(coach.contents("hello", null), [{ role: "user", parts: [{ text: "hello" }] }]);
});
test("context is bounded, selected-date-specific and totals exclude plans", () => {
  const result = coach.nutritionContext({ ...context(), consumed: { calories: 0 },
    planned: [food], kitchen: [{ name: "Eggs" }] }, "2026-09-14");
  assert.equal(result.consumed.calories, 500);
  assert.equal(result.remaining.calories, -100);
  assert.equal(result.kitchen, undefined);
  assert.equal(result.planned, undefined);
  assert.equal(coach.nutritionContext(context(), "2026-09-15"), null);
});
test("missing/malformed/oversized context never rejects chat", () => {
  for (const value of [null, {}, "invalid",
    { ...context(), foods: [null] },
    { ...context(), foods: Array(101).fill(food) },
    { ...context(), foods: [{ ...food, name: "x".repeat(50000) }] }]) {
    assert.equal(coach.nutritionContext(value, "2026-09-14"), null);
  }
  assert.equal(coach.nutritionContext({ ...context(), targets: null }, "2026-09-14").remaining, null);
  assert.equal(coach.date("2026-02-30"), null);
});
