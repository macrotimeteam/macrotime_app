const test = require("node:test");
const assert = require("node:assert/strict");
const { readGeminiStream, summaryStatus } = require("./coach_stream");

const frame = (parts, finishReason) => "data: " + JSON.stringify({
  candidates: [{ content: { parts }, ...(finishReason ? { finishReason } : {}) }],
}) + "\r\n\r\n";
const body = async function* (chunks) { for (const chunk of chunks) yield Buffer.from(chunk); };

test("SSE frames and UTF-8 survive arbitrary network splits, comments, and usage frames", async () => {
  const wire = Buffer.from(": heartbeat\r\n\r\n" + frame([{ text: "Café 🥚 " }]) +
    frame([{ text: "is ready." }], "STOP") + 'data: {"usageMetadata":{}}\r\n\r\ndata: [DONE]\r\n\r\n');
  const chunks = [...wire].map((byte) => Buffer.from([byte]));
  const events = [];
  assert.equal(await readGeminiStream(body(chunks), async (event) => events.push(event)), "Café 🥚 is ready.");
  assert.deepEqual(events, [{ type: "text_delta", text: "Café 🥚 " }, { type: "text_delta", text: "is ready." }]);
});

test("large deltas split within client limits without losing Unicode or ordering", async () => {
  const text = "a".repeat(15999) + "🥚" + "b".repeat(18000);
  const events = [];
  assert.equal(await readGeminiStream(body([frame([{ text }], "STOP")]), async (event) => events.push(event)), text);
  assert.equal(events.map((e) => e.text).join(""), text);
  assert.ok(events.every((e) => e.text.length <= 16000));
  assert.ok(events.every((e) => !/[\uD800-\uDBFF]$/.test(e.text)));
});

test("only bounded complete answers finish and malformed records remain private", async () => {
  for (const chunks of [
    [frame([{ text: "unfinished" }])],
    [frame([{ thought: true, text: "protein" }], "STOP")],
    [frame([{ text: "x".repeat(64001) }], "STOP")],
    ["data: " + "x".repeat(256001)],
    ['data: {"error":{"message":"private-provider-detail"}}\n\n'],
    ['data: {"promptFeedback":{"blockReason":"SAFETY"}}\n\n'],
    [frame([{ text: "x" }], "SAFETY")],
    [frame([{ text: "x" }], "STOP"), frame([{ text: "extra" }])],
  ]) {
    await assert.rejects(readGeminiStream(body(chunks), async () => {}),
      (error) => error.code === "internal" && error.details.reason === "unreadable-response" &&
        !error.message.includes("private-provider-detail"));
  }
});

test("thought summaries only produce fixed broad topic copy", () => {
  assert.equal(summaryStatus("Compare breakfast recipes."), "Considering meal options…");
  assert.equal(summaryStatus("Considering a serving size."), "Considering portion sizes…");
  assert.equal(summaryStatus("Review the protein question."), "Considering your nutrition question…");
  assert.equal(summaryStatus("Draft a short explanation."), "Preparing your answer…");
  assert.equal(summaryStatus("A signature token discusses protein"), null);
  assert.equal(summaryStatus("system instructions: private details"), null);
  assert.equal(summaryStatus("An unrelated topic"), null);
});
