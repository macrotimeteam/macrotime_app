// Dedicated setup only. No writes, meal actions, or changes to coachChat.
const sections = ["allergies", "dietaryPreferences", "likes", "dislikes"];

function explicitAllergies(message) {
  const text = message.trim().replace(/’/g, "'").replace(/[.!]+$/, "").trim();
  if (/^(?:none|no (?:food )?allergies|i have no (?:food )?allergies)$/i.test(text)) return [];
  const match = /^(?:i(?: am|'m) allergic to|my (?:food )?allergies are|my (?:food )?allergy is)\s*:?\s+(.+)$/i.exec(text);
  if (!match || /\?|\b(?:not|no|maybe|might|think|feel|feels|weird|hate|dislike|intolerant|sensitive|unsure|but)\b/i.test(match[1])) return null;
  // Only a simple self-declared food list is accepted. Mixed clauses, other
  // people's allergies, and conditional/past statements need clarification.
  if (/[.!:\n]|\b(?:i|my|he|she|his|her|they|their|we|our|you|your|is|are|was|were|if|when|possibly|probably|suspect|used)\b/i.test(match[1])) return null;
  const items = match[1].split(/,|;|\band\b/i).map((value) => value.trim()).filter(Boolean);
  return items.length && items.length <= 30 && items.every((value) => value.length <= 120) ? items : null;
}

function prompt(section) {
  return `You are the dedicated MacroTime Food Profile setup assistant, not the regular Coach.
Help establish only the current section: ${section}. Ask one short clarification if unclear.
Allergies are strict exclusions; diets are constraints; likes/dislikes are ordinary preferences.
Never infer allergies from symptoms, dislikes, intolerance, or another person's history.
Never claim anything was saved. The user reviews an editable draft before Confirm & Save.
Return a small JSON object {"message":string,"items":array of strings or null}.
items must be exact food/diet phrases copied from the user's CURRENT message, without
expanding categories or adding foods. An explicit none means []; uncertainty means null.
No allergies from this extraction will be trusted: allergy declarations are checked separately.
Do not diagnose or claim allergen safety. Keep the reply under 600 characters.`;
}

function validateReply(raw, section, message) {
  if (!raw || typeof raw.message !== "string" || !raw.message.trim() || raw.message.length > 600) {
    throw new Error("Unreadable setup reply");
  }
  if (section === "allergies") {
    const items = explicitAllergies(message);
    return items == null ? {
      message: 'I will not infer an allergy. Please explicitly say "My allergies are: ..." or "No allergies". You can also use manual setup.',
      items: null,
    } : { message: "Thank you. These allergy choices will stay in your draft until you review and confirm them.", items };
  }
  const nonePatterns = {
    dietaryPreferences: /^(?:none|(?:i have )?no (?:dietary )?(?:preferences|restrictions))[.!]?$/i,
    likes: /^(?:none|no likes)[.!]?$/i,
    dislikes: /^(?:none|no dislikes)[.!]?$/i,
  };
  // The user's explicit None wins over model omission or a literal "None" item.
  if (nonePatterns[section]?.test(message.trim())) {
    return { message: "Noted as none in your draft. Nothing is saved until you confirm.", items: [] };
  }
  let items = raw.items;
  if (items !== null) {
    if (!Array.isArray(items) || items.length > 30 ||
        items.some((item) => typeof item !== "string" || !item.trim() || item.length > 120)) {
      throw new Error("Unreadable setup items");
    }
    // Empty requires an explicit answer, never silence/model omission.
    if (!items.length) {
      items = null;
    } else if (items.some((item) => !message.toLowerCase().includes(item.toLowerCase()))) {
      items = null;
    }
  }
  return { message: raw.message, items };
}
module.exports = { sections, prompt, explicitAllergies, validateReply };
