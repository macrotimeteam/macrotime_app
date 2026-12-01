"use strict";

const appliances = [
  ["toaster oven", /\btoaster oven\b/g],
  ["air fryer", /\bair[- ]fr(?:y|ier|yer)\b/g],
  ["pressure cooker", /\b(?:pressure cook(?:er)?|instant pot)\b/g],
  ["slow cooker", /\b(?:slow cook(?:er)?|crock[- ]?pot)\b/g],
  ["rice cooker", /\brice cooker\b/g],
  ["food processor", /\bfood processor\b/g],
  ["stovetop", /\b(?:stove[ -]?top|cooktop|stove|hot plate|pan[- ]fr(?:y|ied)|saut[eé](?:ing)?)\b/g],
  ["microwave", /\bmicrowave\b/g],
  ["oven", /\boven\b/g],
  ["blender", /\bblender\b/g],
  ["toaster", /\btoaster\b/g],
  ["grill", /\bgrill\b/g],
  ["deep fryer", /\bdeep[- ]fr(?:y|yer)\b/g],
];

function toolKey(value) {
  return value.trim().replace(/\s+/g, " ").toLowerCase();
}

function canonical(value) {
  const key = toolKey(value);
  const match = appliances.find(([, pattern]) => {
    const found = key.match(pattern);
    return found?.[0] === key;
  });
  return match?.[0] ?? key;
}

function parseKitchenEquipment(raw) {
  if (raw === undefined) return null;
  if (!raw || typeof raw !== "object" || Object.keys(raw).length !== 2 ||
      typeof raw.onlyAvailable !== "boolean" || !Array.isArray(raw.tools) || raw.tools.length > 40 ||
      raw.tools.some(value => typeof value !== "string" || !value.trim() || value.length > 80)) {
    throw Error("invalid cooking tools");
  }
  return { onlyAvailable: raw.onlyAvailable, tools: raw.tools };
}

function checkCookingEquipment(preferences, instructions, equipment) {
  if (!preferences?.onlyAvailable) return;
  if (!Array.isArray(equipment) || equipment.length > 12 ||
      equipment.some(value => typeof value !== "string" || !value.trim() || value.length > 80)) {
    throw Error("List the cooking tools required by the recipe, or an empty list for a no-cook recipe.");
  }
  const allowed = new Set(preferences.tools.map(canonical));
  const required = new Set(equipment.map(canonical));
  for (const instruction of instructions) {
    let step = instruction.toLowerCase();
    const named = new Set();
    for (const [tool, pattern] of appliances) {
      step = step.replace(pattern, () => {
        named.add(tool);
        return " ";
      });
    }
    for (const tool of named) required.add(tool);
    if (!named.size) {
      if (/\b(?:bake|broil|roast|preheat|[34]\d0\s*°?f)\b/.test(step) &&
          !["oven", "air fryer", "toaster oven", "grill"].some(tool => required.has(tool))) required.add("oven");
      if (/\b(?:simmer|boil|sear|heat (?:an? |the )?(?:skillet|pan|pot)|(?:skillet|pan|pot) over (?:low|medium|high))\b/.test(step) &&
          !["stovetop", "rice cooker", "pressure cooker", "slow cooker", "microwave", "grill"].some(tool => required.has(tool))) required.add("stovetop");
    }
  }
  if ([...required].some(tool => !allowed.has(tool))) {
    throw Error("Use only the cooking tools listed in kitchenEquipment. Choose a no-cook recipe if none are available.");
  }
}

module.exports = { parseKitchenEquipment, checkCookingEquipment };
