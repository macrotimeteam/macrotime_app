const planner = require('./grocery_planner');

module.exports = function groceryPlanner({getFirestore, requireAuth, enforceRateLimit, callGemini, parseJsonObject, HttpsError}) {
  return async (request) => {
    const uid = requireAuth(request);
    const input = request.data ?? {};
    let dates;
    try { dates = planner.dateRange(input.startDate, input.days ?? 3); }
    catch (e) { throw new HttpsError('invalid-argument', e.message); }
    const coachRequest = input.coachRequest;
    if (coachRequest !== undefined && (typeof coachRequest !== 'string' ||
      !coachRequest.trim() || coachRequest.length > 4000 ||
      !Number.isInteger(input.currentHour) || input.currentHour < 0 || input.currentHour > 23 ||
      !Number.isInteger(input.currentMinute) || input.currentMinute < 0 || input.currentMinute > 59)) {
      throw new HttpsError('invalid-argument', 'Send a short meal-planning request with a valid time.');
    }
    if (coachRequest !== undefined) {
      try { planner.dateRange(input.currentDate, 1); }
      catch (_) { throw new HttpsError('invalid-argument', 'Choose a valid current date.'); }
    }
    const replace = input.replace;
    if (replace && (!dates.includes(replace.date) || !['breakfast','lunch','dinner'].includes(replace.slot) ||
      typeof replace.feedback !== 'string' || replace.feedback.length > 500)) throw new HttpsError('invalid-argument', 'Choose a valid meal to replace.');
    let adjustment;
    if (input.pendingPlan !== undefined || input.targetSlots !== undefined) {
      if (coachRequest === undefined || replace) throw new HttpsError('invalid-argument', 'Choose a valid adjustment.');
      try { adjustment = planner.adjustmentContext(input.pendingPlan, input.targetSlots, dates); }
      catch (_) { throw new HttpsError('invalid-argument', 'Reload the current meal plan before adjusting.'); }
    }
    const db = getFirestore();
    const user = db.collection('users').doc(uid); // Client cannot supply another owner.
    const [profileDoc, goalsDoc, stock, savedRuns, ...logs] = await Promise.all([
      user.collection('profile').doc('food_preferences').get(),
      user.collection('profile').doc('nutrition_goals').get(),
      user.collection('kitchen').limit(201).get(),
      user.collection('grocery_lists').limit(20).get(),
      ...dates.map(date => user.collection('meal_logs').doc(date).get()),
    ]);
    const raw = profileDoc.data();
    const profile = raw && Object.fromEntries(['allergiesEstablished','allergies',
      'dietaryPreferencesEstablished','dietaryPreferences','likes','dislikes'].map(k => [k, raw[k]]));
    if (profile) {
      // Same normalization and field order as FoodProfile.fingerprint in Flutter.
      for (const key of ['allergies', 'dietaryPreferences', 'likes', 'dislikes']) {
        if (profile[key] == null && ['likes', 'dislikes'].includes(key)) profile[key] = [];
        if (Array.isArray(profile[key])) {
          const seen = new Set();
          profile[key] = profile[key].map(v => typeof v === 'string' ? v.trim().replace(/\s+/g, ' ') : v)
            .filter(v => {
              if (typeof v !== 'string' || !v) return true; // Validation fails closed.
              const key = v.toLowerCase();
              if (seen.has(key)) return false;
              seen.add(key); return true;
            });
        }
      }
    }
    try { planner.restrictions(profile); }
    catch (e) { throw new HttpsError('failed-precondition', e.message); }
    if (adjustment && adjustment.pendingPlan.profileVersion !== JSON.stringify(profile)) {
      throw new HttpsError('failed-precondition', 'Your Food Profile changed. Generate a fresh plan.');
    }
    if (stock.docs.length > 200) throw new HttpsError('failed-precondition', 'AI planning currently supports up to 200 Kitchen items.');
    const goals = goalsDoc.data();
    if (!goals || planner.macros.some(k => !Number.isFinite(goals[k]) || goals[k] < 0 || goals[k] > 100000)) {
      throw new HttpsError('failed-precondition', 'Review your nutrition goals before planning.');
    }
    const inventory = stock.docs.map(d => {
      const item = d.data();
      const positive = v => Number.isFinite(v) && v > 0 && v <= 1000000 ? v : null;
      return {id: d.id, name: String(item.name ?? '').slice(0,200),
        weightGrams: positive(item.weightGrams), count: positive(item.count),
        displayUnit: String(item.displayUnit ?? '').slice(0,30),
        quantity: String(item.quantity ?? '').slice(0,200)};
    }).filter(i => i.name);
    const budgets = {};
    const loggedFoods = {};
    dates.forEach((date, index) => {
      const entries = logs[index].data()?.entries;
      const foods = entries && typeof entries === 'object' ? Object.values(entries).filter(Array.isArray).flat() : [];
      loggedFoods[date] = foods.slice(0,100).map(f => ({name: String(f?.name ?? '').slice(0,200),
        portion: String(f?.portion ?? '').slice(0,200), period: String(f?.period ?? '').slice(0,30)}));
      budgets[date] = Object.fromEntries(planner.macros.map(k => [k, Math.max(0, goals[k] - foods.reduce((sum, food) => {
        const value = food?.[k] ?? food?.['base' + k[0].toUpperCase() + k.slice(1)];
        return sum + (Number.isFinite(value) && value >= 0 ? value : 0);
      }, 0))]));
    });
    const dailyRemaining = Object.fromEntries(Object.entries(budgets).map(([date, value]) => [date, {...value}]));
    // Other meals in the draft constrain a replacement's remaining daily budget.
    let previousMeals = [];
    if (replace || coachRequest !== undefined) {
      if (!Array.isArray(input.previousMeals) || input.previousMeals.length > 9 || JSON.stringify(input.previousMeals).length > 50000) throw new HttpsError('invalid-argument', 'Reload the meal proposal.');
      previousMeals = input.previousMeals.filter(m => m && dates.includes(m.date)).map(m => ({
        date: m.date, slot: m.slot, name: String(m.name ?? '').slice(0,160),
        ...Object.fromEntries(planner.macros.map(k => [k, Number.isFinite(m[k]) && m[k] >= 0 ? m[k] : 0])),
      }));
      for (const meal of previousMeals) {
        if (replace && meal.date === replace.date && meal.slot !== replace.slot) {
          for (const k of planner.macros) budgets[meal.date][k] = Math.max(0, budgets[meal.date][k] - meal[k]);
        }
      }
    }
    if (adjustment) {
      previousMeals = adjustment.pendingPlan.meals;
      for (const meal of previousMeals) {
        if (!adjustment.requestedSlots.some(s => s.date === meal.date && s.slot === meal.slot)) {
          for (const k of planner.macros) budgets[meal.date][k] = Math.max(0, budgets[meal.date][k] - meal[k]);
        }
      }
    }
    const acceptedMeals = savedRuns.docs.flatMap(d => {
      const meals = d.data().acceptedMeals;
      return Array.isArray(meals) ? meals.filter(m => m && dates.includes(m.date)).slice(0,9).map(m => ({
        date:m.date, slot:String(m.slot ?? '').slice(0,20), name:String(m.name ?? '').slice(0,160),
      })) : [];
    }).slice(0,27);
    const requestedSlots = adjustment?.requestedSlots ?? dates.flatMap(date => ['breakfast', 'lunch', 'dinner']
      .filter(slot => !(coachRequest !== undefined && input.restOfDay === true && date === input.currentDate) ||
        (slot === 'dinner' || (slot === 'lunch' ? input.currentHour < 16 : input.currentHour < 11)))
      .map(slot => ({date, slot})));
    const context = {profile, dates, inventory, budgets, acceptedMeals, replace: replace ?? null, previousMeals,
      ...(adjustment ? {pendingPlan:adjustment.pendingPlan, dailyRemaining,
        targets:Object.fromEntries(planner.macros.map(k => [k, goals[k]]))} : {}),
      ...(coachRequest === undefined ? {} : {coachRequest, requestedSlots, loggedFoods,
        currentTime: {date: input.currentDate, hour: input.currentHour, minute: input.currentMinute}})};
    await enforceRateLimit(uid, 'ai');
    const text = await callGemini({contents: [{role: 'user', parts: [{text: 'Propose meals for review.'}]}],
      systemInstruction: planner.prompt(context), jsonResponse: true});
    try {
      return {...planner.validate(parseJsonObject(text), context), profileVersion: JSON.stringify(profile)};
    } catch (e) {
      // Never send parser excerpts or model-controlled strings to a client.
      throw new HttpsError('failed-precondition', 'The meal proposal could not be checked. Please try again.');
    }
  };
};
