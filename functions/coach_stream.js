const { HttpsError } = require("firebase-functions/v2/https");
const { TextDecoder } = require("node:util");

const MAX_ANSWER = 64000;
const MAX_DELTA = 16000;

function unreadable() {
  return new HttpsError(
    "internal",
    "The AI Coach response was interrupted. Please try again!",
    { reason: "unreadable-response" },
  );
}

// Only documented, provider-generated thought summaries enter this classifier.
// Its output is fixed product copy: provider prose, signatures, instructions,
// and raw reasoning never leave the server or enter history/logs.
function summaryStatus(summary) {
  if (
    /system|developer|instruction|prompt|signature|token|json|tool|secret|api.?key|chain.of.thought/i.test(
      summary,
    )
  ) {
    return null;
  }
  if (/\b(portion|serving|quantity|quantities|amounts)\b/i.test(summary)) {
    return "Considering portion sizes…";
  }
  if (
    /\b(meals?|recipes?|breakfast|lunch|dinner|food options)\b/i.test(summary)
  ) {
    return "Considering meal options…";
  }
  if (
    /\b(nutrition|macros?|protein|carbohydrates?|calories|dietary)\b/i.test(
      summary,
    )
  ) {
    return "Considering your nutrition question…";
  }
  if (/\b(answer|response|explanation)\b/i.test(summary)) {
    return "Preparing your answer…";
  }
  return null;
}

// Gemini's REST stream uses SSE. HTTP chunks are not SSE/JSON/UTF-8 boundaries.
// Bound both the wire buffer and accumulated reply, and require a real STOP so
// an interrupted HTTP body cannot be mistaken for a completed answer.
async function readGeminiStream(body, emit) {
  if (!body?.[Symbol.asyncIterator]) throw unreadable();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let buffer = "",
    answer = "",
    summaries = "",
    lastSummary = "";
  let received = 0,
    events = 0,
    finished = false;
  const parseEvent = async (frame) => {
    const data = frame
      .split(/\r?\n/)
      .filter((line) => line.startsWith("data:"))
      .map((line) => line.slice(5).replace(/^ /, ""))
      .join("\n");
    if (!data || data === "[DONE]") return;
    if (++events > 2048) throw unreadable();
    let decoded;
    try {
      decoded = JSON.parse(data);
    } catch (_) {
      throw unreadable();
    }
    if (
      !decoded ||
      typeof decoded !== "object" ||
      Array.isArray(decoded) ||
      decoded.error ||
      decoded.promptFeedback?.blockReason
    )
      throw unreadable();
    const candidate = decoded.candidates?.[0];
    if (!candidate) return; // Usage-only chunks are allowed.
    if (finished) throw unreadable();
    const parts = candidate.content?.parts;
    if (parts !== undefined && !Array.isArray(parts)) throw unreadable();
    for (const part of parts ?? []) {
      if (!part || typeof part.text !== "string") continue;
      if (part.thought === true) {
        if (answer) continue;
        summaries = (summaries + part.text).slice(-2048);
        const status = summaryStatus(summaries);
        if (status && status !== lastSummary) {
          lastSummary = status;
          await emit({ type: "thought_summary", text: status });
        }
        continue;
      }
      if (answer.length + part.text.length > MAX_ANSWER) throw unreadable();
      answer += part.text;
      summaries = "";
      for (let offset = 0; offset < part.text.length; ) {
        let end = Math.min(offset + MAX_DELTA, part.text.length);
        // Do not split UTF-16 surrogate pairs between callable chunks.
        if (
          end < part.text.length &&
          /[\uD800-\uDBFF]/.test(part.text[end - 1])
        )
          end--;
        await emit({ type: "text_delta", text: part.text.slice(offset, end) });
        offset = end;
      }
    }
    if (candidate.finishReason) {
      if (candidate.finishReason !== "STOP") throw unreadable();
      finished = true;
    }
  };
  const consumeFrames = async () => {
    let separator;
    while ((separator = /\r?\n\r?\n/.exec(buffer))) {
      const frame = buffer.slice(0, separator.index);
      buffer = buffer.slice(separator.index + separator[0].length);
      await parseEvent(frame);
    }
    if (buffer.length > 256000) throw unreadable();
  };
  for await (const chunk of body) {
    received += chunk.byteLength;
    if (received > 1000000) throw unreadable();
    buffer += decoder.decode(chunk, { stream: true });
    await consumeFrames();
  }
  buffer += decoder.decode();
  await consumeFrames();
  if (buffer.trim()) await parseEvent(buffer);
  if (!finished || !answer.trim()) throw unreadable();
  return answer.trim();
}

module.exports = { readGeminiStream, summaryStatus };
