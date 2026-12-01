"use strict";

// Gemini handles semantic requests. Clear requests for a new draft can show
// the mode choice immediately; the typed contract still verifies execution.
const kinds = ["schedule", "nutrition", "protein_budget", "recipe", "generation", "undo", "discard", "log", "recalculate", "edit_log", "move_log", "delete_log", "preferences"];
const mealReport = /\b(?:i|we)(?: ve)? (?:(?:just|actually|already|only) )*(?:ate|eaten|had|ordered|got|grabbed)\b/;
function isMealReport(message) {
  return mealReport.test(message.toLowerCase().replace(/[^a-z0-9]+/g, " "));
}

function isProteinBudgetRequest(message) {
  const text = message.toLowerCase();
  return /\bprotein\b/.test(text) && /\bcalories?\b/.test(text) &&
    /\b(?:closest|closer|hit|reach|maximi[sz]e|more|higher|increase|improve|prioriti[sz]e)\b/.test(text) &&
    /\b(?:without (?:going )?over|without exceed(?:ing)?|under|within|cap|limit|stay below|no more than|not exceed)\b/.test(text) &&
    !/\b(?:don.t|do not) (?:change|edit|adjust|replan)\b/.test(text) && !isMealReport(message);
}

function isClearNewPlanRequest(message, hasCurrentPlan) {
  const text = message.toLowerCase().replace(/[^a-z0-9\s]/g, " ").trim();
  if (isMealReport(message)) return false;
  if (/\b(?:(?:(?:i|we) (?:really |now )?(?:like|love|hate|dislike|prefer|have|own|use)|(?:i|we) (?:don t|dont|do not|no longer) (?:like|have|own|use)|my favorite|remember that|add to my|put on my))\b/.test(text)) return false;
  if (/\b(?:do not|don t|dont|never|stop)\s+(?:plan|make|create|generate)\b/.test(text) ||
      /^(?:what|how|why|is|are|does|should|would)\b/.test(text)) return false;
  if (/\b(?:plan|make|create|build|give|suggest|generate)\b/.test(text) &&
      /\b(?:meals|meal plans?)\b/.test(text)) return true;
  if (/\b(?:make|create|build|generate|start)\b.{0,40}\b(?:a\s+)?(?:new|another)\s+(?:meal\s+)?plan\b/.test(text)) return true;
  if (/\b(?:need|want)\b.{0,40}\bmeals?\b.{0,40}\b(?:for|on|today|tomorrow)\b/.test(text)) return true;
  return !hasCurrentPlan && /^(?:please\s+)?plan\s+(?:my\s+)?(?:breakfast|lunch|dinner|snack|today|tomorrow)\b/.test(text);
}
const intentTool = {
  name: "interpret_request",
  description: "Interpret the user's whole message using the current plan, goals and history. A request for a NEW draft is generation; a change to the active draft is not. For a request to get closer to the daily protein goal while keeping calories within the daily goal, select protein_budget when a current plan exists. The user asking whether the current plan is the closest can request that improvement. Nutrition and cooking questions are conversation, including questions about a current meal, unless the user asks to edit it. Select current meal IDs automatically. Missing meal/ingredient choices are NOT missing information for a nutrition adjustment. A correction to the amount already eaten uses edit_log with the existing Meal Log ID and the requested new serving count. Resolve the original meal’s date from the log and chat, even after midnight. Include generation when the user also wants the remaining meals rebalanced. Only use a new log action when it is a separate meal entry. Infer ordinary lunch/dinner AM/PM from context. For a reported restaurant meal with no dish or order, choose clarification with missing_menu_item before any logging or replanning. The restaurant name alone is not a dish. If the last Coach question asked what the user ordered, interpret their reply with the original restaurant, meal slot, date, and any requested plan adjustment. Record persistent food likes, dislikes and cooking equipment as a preferences action when stated, including when the same message also requests planning or a recipe change. A one-time preference or a comment about the current plan is not a lasting preference. Distinguish genuine conversation and essential clarification from supported actions. Record each requested action, not reasoning.",
  parameters: { type: "OBJECT", properties: {
    mode: { type: "STRING", enum: ["action", "conversation", "clarification"] },
    actions: { type: "ARRAY", items: { type: "OBJECT", properties: {
      kind: { type: "STRING", enum: kinds },
      mealIds: { type: "ARRAY", items: { type: "STRING" } },
      nutrient: { type: "STRING", enum: ["calories", "protein", "carbs", "fat"] },
      direction: { type: "STRING", enum: ["decrease", "increase"] },
      time: { type: "STRING", description: "Exact requested meal time, when known, in HH:mm." },
      servings: { type: "NUMBER", description: "For edit_log only, the new absolute serving count explicitly reported by the user (half is 0.5)." },
      completeDay: { type: "BOOLEAN", description: "For freely generated complete-day plans only." },
    }, required: ["kind"] } },
    clarificationReason: { type: "STRING", enum: ["unclear_change", "conflicting_time", "missing_portion", "missing_menu_item", "conflicting_date", "medical_safety", "unavailable_capability"] },
    restaurantOrder: { type: "OBJECT", description: "For a restaurant meal the user says they ate, Include this field for every reported restaurant meal once the items, date and slot are known, including a reply to Coach's clarification. If Coach previously logged part of the order and asked about the rest, use the original restaurant, slot and date, retain any requested replanning, and include only the outstanding items. Infer the restaurant from a distinctive menu name when clear. Leave out items when asking which dish they had.",
      properties: {
        restaurant: { type: "STRING" },
        items: { type: "ARRAY", items: { type: "OBJECT", properties: {
          name: { type: "STRING", description: "One dish, side, or drink per entry with its exact size and customization. Split combo components the user names into separate items with their own servings." },
          servings: { type: "NUMBER", description: "How much of one normal order the user actually ate. Half an order is 0.5; keep the menu item name separate from quantity." },
        }, required: ["name", "servings"] } },
        date: { type: "STRING", description: "YYYY-MM-DD using the original meal request" },
        slot: { type: "STRING", enum: ["breakfast", "lunch", "dinner", "snack"] },
      }, required: ["restaurant"] },
  }, required: ["mode", "actions"] },
};
function validateIntent(raw, current, localMeals = []) {
  if (!raw || !["action", "conversation", "clarification"].includes(raw.mode) ||
      Object.keys(raw).some(k => !["mode", "actions", "clarificationReason", "restaurantOrder"].includes(k)) ||
      !Array.isArray(raw.actions) || raw.actions.length > 12 ||
      (raw.mode === "action") !== (raw.actions.length > 0) ||
      (raw.mode === "clarification" && !intentTool.parameters.properties.clarificationReason.enum.includes(raw.clarificationReason))) throw Error("semantic request");
  for (const action of raw.actions) {
    if (!action || !kinds.includes(action.kind) || Object.keys(action).some(k =>
      !["kind", "mealIds", "nutrient", "direction", "time", "servings", "completeDay"].includes(k))) throw Error("semantic action");
    if (action.mealIds != null && (!Array.isArray(action.mealIds) || action.mealIds.length > 12 ||
        new Set(action.mealIds).size !== action.mealIds.length || action.mealIds.some(id => !(action.kind.endsWith("_log") ? localMeals : current?.meals)?.some(m => m.id === id)))) throw Error("semantic target");
    if (["schedule", "nutrition", "recipe", "recalculate", "edit_log", "move_log", "delete_log"].includes(action.kind) && !action.mealIds?.length) throw Error("select current meals automatically");
    if (action.kind === "nutrition" && (!["calories", "protein", "carbs", "fat"].includes(action.nutrient) ||
        !["decrease", "increase"].includes(action.direction))) throw Error("nutrition objective");
    if (action.time != null && !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(action.time)) throw Error("semantic clock");
    if (action.servings != null && (action.kind !== "edit_log" || !Number.isFinite(action.servings) ||
        action.servings <= 0 || action.servings > 20 || action.mealIds.length !== 1)) throw Error("semantic serving count");
    if (action.kind === "generation" && action.completeDay != null &&
        typeof action.completeDay !== "boolean") throw Error("generation scope");
  }
  const order = raw.restaurantOrder;
  if (order != null) {
    if (typeof order !== "object" || Array.isArray(order) ||
        Object.keys(order).some(key => !["restaurant", "items", "date", "slot"].includes(key)) ||
        typeof order.restaurant !== "string" || !order.restaurant.trim() || order.restaurant.length > 100) throw Error("restaurant order");
    if (raw.mode === "action" && (!raw.actions.some(action => action.kind === "log") ||
        !/^\d{4}-\d{2}-\d{2}$/.test(order.date) ||
        !["breakfast", "lunch", "dinner", "snack"].includes(order.slot) ||
        !Array.isArray(order.items) || !order.items.length || order.items.length > 8 ||
        order.items.some(item => !item || typeof item.name !== "string" || !item.name.trim() || item.name.length > 120 ||
          !Number.isFinite(item.servings) || item.servings <= 0 || item.servings > 20))) throw Error("restaurant items or meal slot");
  }
  const intent = structuredClone(raw);
  for (const action of intent.actions) {
    if (action.kind === "generation") action.completeDay ??= false;
  }
  return intent;
}
const toolKinds = {
  set_meal_times: ["schedule"], edit_meals: ["recipe", "nutrition"],
  adjust_ingredient_portions: ["recipe", "nutrition"], recalculate_nutrition: ["recalculate"],
  update_cooking_instructions: ["recipe"], update_preferences: ["preferences"], replace_plan: ["generation", "protein_budget"], restore_plan: ["undo"], discard_plan: ["discard"], log_food: ["log"], log_manual_meal: ["log"], log_restaurant_food: ["log"],
  edit_logged_meal: ["edit_log"], move_logged_meal: ["move_log"], delete_logged_meal: ["delete_log"],
};
function assertScope(intent, tool, ids = []) {
  const actions = intent?.mode === "action" ? intent.actions.filter(a => toolKinds[tool]?.includes(a.kind)) : [];
  if (!actions.length || ids.some(id => !actions.some(a => a.mealIds?.includes(id)))) throw Error("tool does not match interpreted request");
}
function verifyGoals(intent, before, after, receipts, grounded) {
  if (intent.mode !== "action") return [];
  const issues = [];
  for (const action of intent.actions) {
    const matching = receipts.filter(r => toolKinds[r.tool]?.includes(action.kind));
    if (!matching.length || action.mealIds?.some(id => !matching.some(r => r.mealIds?.includes(id)))) {
      issues.push({ action, error: "Execute the requested action on its selected meals before finishing." }); continue;
    }
    if (action.kind === "schedule" && action.time && action.mealIds.some(id => after?.meals.find(m => m.id === id)?.time !== action.time)) {
      issues.push({ action, error: "Use the interpreted requested time exactly; do not regenerate food." });
    }
    if (action.kind !== "nutrition") continue;
    let actualBefore = 0, actualAfter = 0;
    const missing = action.mealIds.filter(id => !grounded.has(id));
    if (missing.length) { issues.push({ action, error: "Look up original meal nutrition with get_meal_nutrition before asserting a nutrient change.", missing }); continue; }
    for (const id of action.mealIds) {
      actualBefore += grounded.get(id).nutrition[action.nutrient];
      actualAfter += after?.meals.find(m => m.id === id)?.nutrition[action.nutrient] ?? NaN;
    }
    const sum = plan => plan?.meals.reduce((total, meal) => total + meal.nutrition[action.nutrient], 0) ?? NaN;
    const displayedBefore = sum(before), displayedAfter = sum(after);
    const sign = action.direction === "decrease" ? -1 : 1;
    const counteracted = action.direction === "decrease" && after?.meals.some(meal => {
      const old = before?.meals.find(m => m.id === meal.id);
      return old && meal.nutrition[action.nutrient] > old.nutrition[action.nutrient] + 1e-6;
    });
    if (![actualBefore, actualAfter, displayedBefore, displayedAfter].every(Number.isFinite) ||
        sign * (actualAfter - actualBefore) <= 1e-6 || sign * (displayedAfter - displayedBefore) <= 1e-6 || counteracted) {
      issues.push({ action, error: "The requested nutrient direction must be real in database calculations AND visible plan totals. Do not offset a reduction in another meal or report a no-op as success.",
        actualBefore, actualAfter, displayedBefore, displayedAfter });
    }
  }
  return issues;
}
module.exports = { intentTool, isClearNewPlanRequest, isMealReport, isProteinBudgetRequest, validateIntent, assertScope, verifyGoals };
