"use strict";

const { randomUUID } = require("node:crypto");
const { applyPreferenceChanges } = require("./coach_preferences");

// Match the Flutter AccountStore snapshot format.
const chunkSize = 160000;
const maxChunks = 100;
const chunk = (ref, index) => ref.collection("chunks").doc(String(index));

async function readFoodProfile(ref, transaction) {
  const get = target => transaction ? transaction.get(target) : target.get();
  for (let attempt = 0; attempt < (transaction ? 1 : 3); attempt++) {
    const header = (await get(ref)).data();
    if (!header) return { data: null, chunks: 0 };
    const { revision, chunks } = header;
    if (typeof revision !== "string" || !Number.isInteger(chunks) || chunks < 1 || chunks > maxChunks) {
      throw Error("invalid food profile snapshot");
    }
    const parts = await Promise.all(Array.from({ length: chunks }, async (_, index) =>
      (await get(chunk(ref, index))).data()));
    if (!parts.every(part => part?.revision === revision && typeof part.value === "string")) continue;
    const data = JSON.parse(parts.map(part => part.value).join(""));
    if (!data || typeof data !== "object" || Array.isArray(data)) throw Error("invalid food profile");
    return { data, chunks };
  }
  throw Error("food profile changed while loading");
}

function writeFoodProfile(transaction, ref, profile, previousCount) {
  const value = JSON.stringify(profile);
  const revision = randomUUID();
  let count = 0;
  for (let offset = 0; offset < value.length;) {
    let end = Math.min(offset + chunkSize, value.length);
    if (end < value.length && (value.charCodeAt(end - 1) & 0xfc00) === 0xd800) end--;
    if (count === maxChunks) throw Error("food profile snapshot is too large");
    transaction.set(chunk(ref, count++), { revision, value: value.slice(offset, end) });
    offset = end;
  }
  for (let index = count; index < previousCount; index++) transaction.delete(chunk(ref, index));
  transaction.set(ref, { revision, chunks: count });
}

const foodList = value => Array.isArray(value) ? value.filter(item => typeof item === "string" && item.trim()) : [];
const foodPreferences = profile => ({ likes: foodList(profile?.likes), dislikes: foodList(profile?.dislikes) });

function mergeFoodPreferences(profile, remembered, changes = []) {
  const { likes, dislikes } = foodPreferences(remembered);
  const merged = applyPreferenceChanges(foodPreferences(profile), [
    { operation: "like", items: likes },
    { operation: "dislike", items: dislikes },
    ...changes,
  ], { maxFoods: Infinity });
  return foodPreferences(merged);
}

module.exports = { readFoodProfile, writeFoodProfile, foodPreferences, mergeFoodPreferences };
