const test = require('node:test');
const assert = require('node:assert/strict');
const planner = require('./grocery_planner');
const createHandler = require('./grocery_planner_callable');
const profile = {allergiesEstablished:true,allergies:[],dietaryPreferencesEstablished:true,dietaryPreferences:[],likes:['rice'],dislikes:['mushrooms']};
const context = (patch={}) => ({profile,dates:['2026-09-17'],inventory:[],budgets:{'2026-09-17':{calories:2000,protein:150,carbs:250,fat:70}},...patch});
const meal = (slot='breakfast',name='Rice') => ({date:'2026-09-17',slot,name,instructions:'Cook and serve.',calories:400,protein:20,carbs:60,fat:10,
  ingredients:[{name,amount:100,unit:'g',kitchenItemId:null,category:'pantry'}]});
const proposal = name => ({meals:['breakfast','lunch','dinner'].map(s=>meal(s,name))});

test('malformed model fields never survive structured validation', () => {
  for (const patch of [
    {name: '**Meal 1**'}, {name: '{"meals":[]}'}, {name: 'null'},
    {name: '```json'}, {name: null}, {calories: NaN}, {fat: Infinity},
    {carbs: -1}, {ingredients: [null]}, {ingredients: []},
    {instructions: ''}, {steps: 'raw recipe'}, {steps: [{text: {raw: 'data'}}]},
  ]) {
    const data = proposal('Rice');
    Object.assign(data.meals[0], patch);
    assert.throws(() => planner.validate(data, context()));
  }
});
test('short date windows preserve rollover and reject seven days',()=>{
  assert.deepEqual(planner.dateRange('2026-12-31',3),['2026-12-31','2027-01-01','2027-01-02']);
  assert.throws(()=>planner.dateRange('2026-02-30',3));assert.throws(()=>planner.dateRange('2026-09-17',7));
});
test('allergies and dietary exclusions are enforced after generation',()=>{
  for(const allergy of ['Peanuts','Shellfish','Dairy','Eggs','Soy','Wheat','Sesame','Tree nuts']) {
    const name = {Peanuts:'Peanut sauce',Shellfish:'Shrimp',Dairy:'Yogurt',Eggs:'Egg',Soy:'Tofu',Wheat:'Pasta',Sesame:'Tahini','Tree nuts':'Cashew'}[allergy];
    assert.throws(()=>planner.validate(proposal(name),context({profile:{...profile,allergies:[allergy]}})));
  }
  for(const diet of ['Vegetarian','Vegan','Pescatarian','Halal','Kosher']) {
    assert.throws(()=>planner.validate(proposal('Chicken'),context({profile:{...profile,dietaryPreferences:[diet]}})));
  }
  assert.throws(()=>planner.validate(proposal('Milk'),context({profile:{...profile,dietaryPreferences:['Vegan']}})));
  assert.throws(()=>planner.restrictions({...profile,allergiesEstablished:false}));
  assert.throws(()=>planner.restrictions({...profile,dietaryPreferences:['Unrecognized restriction']}));
  assert.equal(planner.validate(proposal('Rice'),context()).meals.length,3);
});
test('macros, complete slots, ingredient amounts, and exact inventory references are checked',()=>{
  assert.throws(()=>planner.validate({meals:[meal()]},context()));
  assert.throws(()=>planner.validate(proposal('Rice'),context({budgets:{'2026-09-17':{calories:100,protein:20,carbs:10,fat:3}}})));
  const data=proposal('Rice');data.meals[0].ingredients[0].kitchenItemId='wrong';
  assert.equal(planner.validate(data,context({inventory:[{id:'wrong',name:'Brown rice'}]})).meals[0].ingredients[0].kitchenItemId,null);
  data.meals[0].ingredients[0].amount=-1;assert.throws(()=>planner.validate(data,context()));
  const prompt=planner.prompt(context()); assert.match(prompt,/rice/);assert.match(prompt,/mushrooms/);assert.match(prompt,/Favor likes; avoid dislikes/);
});

test('allergen matching handles plurals and aliases without substring false positives', () => {
  for (const [allergy, food] of [['Eggs', 'Eggs'], ['Tree nut', 'Walnuts'], ['Dairy', 'Paneer'], ['Gluten', 'Barley']]) {
    assert.throws(() => planner.validate(proposal(food), context({profile:{...profile, allergies:[allergy]}})));
  }
  assert.equal(planner.validate(proposal('Eggplant'), context({profile:{...profile, dietaryPreferences:['Vegan']}})).meals.length, 3);
  assert.throws(() => planner.validate(proposal('Barley'), context({profile:{...profile, dietaryPreferences:['Gluten free']}})));
  assert.throws(() => planner.validate(proposal('Whey'), context({profile:{...profile, dietaryPreferences:['Dairy-free']}})));
});

test('replacement stays in its requested slot and cannot exceed its remaining budget', () => {
  const ctx = context({replace:{date:'2026-09-17', slot:'lunch', feedback:'More rice'}});
  assert.throws(() => planner.validate({meals:[meal('dinner')]}, ctx));
  assert.equal(planner.validate({meals:[meal('lunch')]}, ctx).meals[0].slot, 'lunch');
  ctx.budgets['2026-09-17'].calories = 100;
  assert.throws(() => planner.validate({meals:[meal('lunch')]}, ctx));
});
test('dedicated callable reads only authenticated owner context and never writes app data',async()=>{
  const paths=[], prompts=[], quotas=[];
  let modelText = JSON.stringify(proposal('Rice'));
  const docs={
    'users/alice/profile/food_preferences':profile,
    'users/alice/profile/nutrition_goals':{calories:2000,protein:150,carbs:250,fat:70},
    'users/alice/meal_logs/2026-09-17':{entries:{12:[{calories:200,protein:5,carbs:20,fat:3}]}},
  };
  const collection = path => ({doc:id=>({get:async()=>{paths.push(path+'/'+id);return {data:()=>docs[path+'/'+id]};},collection:child=>collection(path+'/'+id+'/'+child)}),
    limit:()=>({get:async()=>{paths.push(path);return {docs:[{id:'r',data:()=>({name:'Rice',quantity:'some'})}]};}})});
  class HttpsError extends Error {constructor(code,message){super(message);this.code=code;}}
  const handler=createHandler({getFirestore:()=>({collection}),requireAuth:r=>{if(!r.auth)throw new HttpsError('unauthenticated','Sign in');return r.auth.uid;},
    enforceRateLimit:async uid=>quotas.push(uid),callGemini:async args=>{prompts.push(args);return modelText;},parseJsonObject:JSON.parse,HttpsError});
  await assert.rejects(handler({data:{}}),e=>e.code==='unauthenticated');
  const result=await handler({auth:{uid:'alice'},data:{uid:'bob',startDate:'2026-09-17',days:1}});
  assert.equal(result.meals.length,3);assert.equal(result.profileVersion,JSON.stringify(profile));
  assert.ok(paths.every(p=>p.startsWith('users/alice/')));assert.deepEqual(quotas,['alice']);
  assert.match(prompts[0].systemInstruction, /"calories":1800/);
  assert.match(prompts[0].systemInstruction, /"weightGrams":null/);
  assert.equal(prompts[0].jsonResponse,true);
  docs['users/alice/app_data/kitchen'] = {revision:'account-stock', chunks:1};
  docs['users/alice/app_data/kitchen/chunks/0'] = {revision:'account-stock', value:JSON.stringify({
    version:1, items:[
      {id:'measured',name:'Oats',quantity:.5,unit:'kilograms'},
      {id:'counted',name:'Bananas',quantity:3,unit:'count'},
      {id:'liquid',name:'Milk',quantity:1,unit:'liters'},
    ],
  })};
  const readsBefore = paths.length;
  await handler({auth:{uid:'alice'},data:{uid:'bob',startDate:'2026-09-17',days:1}});
  assert.match(prompts[1].systemInstruction, /"name":"Oats","quantity":"0.5 kg","displayUnit":"kg","weightGrams":500,"count":null/);
  assert.match(prompts[1].systemInstruction, /"name":"Bananas","quantity":"3 count","displayUnit":"count","weightGrams":null,"count":3/);
  assert.match(prompts[1].systemInstruction, /"name":"Milk","quantity":"1 L","displayUnit":"L","weightGrams":null,"count":null/);
  assert.ok(!paths.slice(readsBefore).includes('users/alice/kitchen'));
  assert.ok(paths.every(p=>p.startsWith('users/alice/')));
  modelText = '```json {"malformed":"**Meal 1**"';
  await assert.rejects(handler({auth:{uid:'alice'},data:{startDate:'2026-09-17',days:1}}),
    e => e.code === 'failed-precondition' && e.message === 'The meal proposal could not be checked. Please try again.');
});

// --- Preference and macro-priority rules (free planning, then constraints) ---

test('10/11. likes and dislikes reach the model as soft preferences', () => {
  const text = planner.prompt(context({profile: {...profile, likes: ['Korean food', 'chicken', 'rice'], dislikes: ['mushrooms']}}));
  assert.match(text, /Favor likes; avoid dislikes/);
  // They travel as data the model weighs, not as validation that rejects meals.
  assert.match(text, /"likes":\["Korean food","chicken","rice"\]/);
  assert.match(text, /"dislikes":\["mushrooms"\]/);
  // A disliked ingredient is discouraged, never treated as an allergy.
  assert.equal(planner.validate(proposal('Mushroom risotto'), context()).meals.length, 3);
});

test('12. likes never override macro feasibility', () => {
  // The user likes rice, but the day has almost no carbohydrate left.
  const tight = context({budgets: {'2026-09-17': {calories: 900, protein: 120, carbs: 30, fat: 30}}});
  assert.throws(() => planner.validate(proposal('Rice'), tight),
    /exceeded your remaining nutrition targets/);
  // A lower-carb plan for the same liked cuisine is accepted.
  const lowCarb = {meals: ['breakfast', 'lunch', 'dinner'].map((slot) => ({
    ...meal(slot, 'Korean chicken lettuce wraps'), calories: 300, protein: 40, carbs: 10, fat: 10,
  }))};
  assert.equal(planner.validate(lowCarb, tight).meals.length, 3);
  assert.match(planner.prompt(tight), /Maximize protein within remaining nutrition targets/);
});

test('13. allergies stay hard exclusions whatever the user likes', () => {
  const allergic = {...profile, allergies: ['Peanuts'], likes: ['peanut sauce', 'satay']};
  assert.throws(() => planner.validate(proposal('Peanut satay'), context({profile: allergic})));
  assert.ok(planner.restrictions(allergic).includes('groundnut'));
  assert.match(planner.prompt(context({profile: allergic})), /Allergies and diets are HARD constraints/);
});

test('14. dietary restrictions stay hard constraints', () => {
  const vegan = {...profile, dietaryPreferences: ['Vegan'], likes: ['chicken']};
  assert.throws(() => planner.validate(proposal('Chicken bowl'), context({profile: vegan})));
  assert.equal(planner.validate(proposal('Tofu rice bowl'), context({profile: vegan})).meals.length, 3);
});

test('15. an entirely new meal is allowed when liked foods do not fit', () => {
  // Nothing in the prompt confines the planner to previously accepted meals.
  const text = planner.prompt(context({acceptedMeals: [{name: 'Chicken and Rice Bowl'}]}));
  assert.match(text, /Decide the best meals for this user first/);
  assert.match(text, /not limited to any saved recipe list/);
  assert.match(text, /acceptedMeals are context only/);
  const invented = {meals: ['breakfast', 'lunch', 'dinner'].map((slot) => meal(slot, 'Gochujang turkey cauliflower bowl'))};
  assert.equal(planner.validate(invented, context()).meals.length, 3);
});

test('structured steps, preparation and servings survive validation', () => {
  const data = proposal('Rice');
  data.meals[0].servings = 2;
  data.meals[0].ingredients[0].preparation = 'Cooked';
  data.meals[0].steps = [
    {text: 'Rinse the rice.', ingredientRefs: ['ingredient0']},
    {text: 'Simmer until tender.', ingredientRefs: ['nope']},
  ];
  const [first] = planner.validate(data, context()).meals;
  assert.equal(first.servings, 2);
  assert.equal(first.ingredients[0].preparation, 'cooked');
  assert.equal(first.ingredients[0].id, 'ingredient0');
  assert.deepEqual(first.steps[0], {stepNumber: 1, text: 'Rinse the rice.', ingredientRefs: ['ingredient0']});
  // A reference to an ingredient that does not exist is dropped, not stored.
  assert.deepEqual(first.steps[1].ingredientRefs, []);
  // Meals without steps still validate; the client derives them from prose.
  assert.deepEqual(planner.validate(proposal('Rice'), context()).meals[0].steps, []);
  assert.throws(() => planner.validate({meals: [{...meal(), steps: [{text: ''}]}, meal('lunch'), meal('dinner')]}, context()));
});

test('Coach exact remaining slots and late-night times survive validation', () => {
  const ctx = context({requestedSlots: [{date:'2026-09-17', slot:'dinner'}],
    currentTime: {date:'2026-09-17', hour:23, minute:45}});
  const result = planner.validate({meals:[meal('dinner')]}, ctx);
  assert.equal(result.meals[0].date, '2026-09-17');
  assert.equal(result.meals[0].hour, 23);
  assert.equal(result.meals[0].minute, 45);
  assert.throws(() => planner.validate({meals:[meal('lunch')]}, ctx));
  assert.throws(() => planner.validate({meals:[{...meal('dinner'), hour:24}]}, ctx));
  const midnight = planner.validate({meals:[{...meal('dinner'), hour:0, minute:15}]},
    context({replace:{date:'2026-09-17', slot:'dinner'}}));
  assert.equal(midnight.meals[0].hour, 0);
  assert.equal(midnight.meals[0].date, '2026-09-17');
});

test('Coach revision reuses authenticated planner context without writes or budget double subtraction', async () => {
  const paths = [], prompts = [];
  const docs = {
    'users/alice/profile/food_preferences': profile,
    'users/alice/profile/nutrition_goals': {calories:2000,protein:150,carbs:250,fat:70},
    'users/alice/meal_logs/2026-09-17': {entries:{8:[{name:'Eggplant',period:'breakfast',calories:200}]}},
  };
  const collection = path => ({doc: id => ({get: async () => {paths.push(path+'/'+id); return {data:()=>docs[path+'/'+id]};},
    collection: child => collection(path+'/'+id+'/'+child)}), limit: () => ({get: async()=>({docs:[]})})});
  class HttpsError extends Error {constructor(code,message){super(message);this.code=code;}}
  const handler = createHandler({getFirestore:()=>({collection}), requireAuth:r=>r.auth.uid,
    enforceRateLimit:async()=>{}, parseJsonObject:JSON.parse, HttpsError,
    callGemini:async args=>{prompts.push(args);return JSON.stringify({meals:[meal('dinner')]});}});
  const input = {startDate:'2026-09-17', days:1, coachRequest:'less carbs for dinner',
    currentDate:'2026-09-17', currentHour:17, currentMinute:30, restOfDay:true,
    previousMeals:[meal('dinner')], uid:'bob'};
  const result = await handler({auth:{uid:'alice'},data:input});
  assert.equal(result.meals.length,1);
  assert.ok(paths.every(p=>p.startsWith('users/alice/')));
  assert.match(prompts[0].systemInstruction, /"calories":1800/);
  assert.match(prompts[0].systemInstruction, /"coachRequest":"less carbs for dinner"/);
  assert.match(prompts[0].systemInstruction, /"name":"Eggplant"/);
  assert.equal(prompts[0].jsonResponse,true);
  await assert.rejects(handler({auth:{uid:'alice'},data:{...input,coachRequest:'x'.repeat(4001)}}),
    e=>e.code==='invalid-argument');
  await assert.rejects(handler({auth:{uid:'alice'},data:{...input,previousMeals:Array(10).fill(meal())}}),
    e=>e.code==='invalid-argument');
});

function pendingSnapshot() {
  return {id:'reviewed-v1', profileVersion:JSON.stringify(profile),
    meals:['breakfast','lunch','dinner'].map(slot => ({...meal(slot), hour:12,minute:0,
      canonicalMealId:`recipe-${slot}`, recipeVersion:1,
      ingredients:[{id:'ingredient0',name:'rice',amount:100,unit:'g'}],
      resolvedIngredients:[{canonicalIngredientId:'ingredient0',resolvedAmount:90,resolvedUnit:'g',
        kitchenItemId:'k1',kitchenProductName:'My rice',kitchenBrand:'My brand',
        nutritionForResolvedAmount:{calories:400,protein:20,carbs:60,fat:10}}],
      resolvedNutrition:{calories:400,protein:20,carbs:60,fat:10}}))};
}

test('pending context is bounded, typed, strips unknown fields and validates exact target slots', () => {
  const raw = pendingSnapshot();
  raw.uid = 'another-owner';
  const result = planner.adjustmentContext(raw,[{date:'2026-09-17',slot:'lunch'}],['2026-09-17']);
  assert.equal(result.pendingPlan.uid,undefined);
  assert.equal(result.pendingPlan.meals[1].canonicalMealId,'recipe-lunch');
  assert.equal(result.pendingPlan.meals[1].resolvedIngredients[0].kitchenItemId,'k1');
  assert.equal(result.pendingPlan.projectedTotals['2026-09-17'].calories,1200);
  for (const mutate of [
    p => p.meals[0].resolvedIngredients[0].resolvedAmount = -1,
    p => p.meals[0].ingredients[0].unit = 'unknown',
    p => p.meals[0].resolvedNutrition.protein = Infinity,
    p => p.meals[0].canonicalMealId = null,
    p => p.meals.push(p.meals[0]),
  ]) {
    const broken=pendingSnapshot();mutate(broken);
    assert.throws(()=>planner.adjustmentContext(broken,result.requestedSlots,['2026-09-17']));
  }
  assert.throws(()=>planner.adjustmentContext(raw,[{date:'2026-09-18',slot:'lunch'}],['2026-09-17']));
  assert.throws(()=>planner.adjustmentContext(raw,Array(10).fill(result.requestedSlots[0]),['2026-09-17']));
});

test('targeted Coach edit uses full current plan and subtracts retained meals only once', async () => {
  const prompts = [], paths = [];
  const docs = {
    'users/alice/profile/food_preferences':profile,
    'users/alice/profile/nutrition_goals':{calories:2000,protein:150,carbs:250,fat:70},
    'users/alice/meal_logs/2026-09-17':{entries:{8:[{name:'Eggplant',calories:200,protein:5,carbs:20,fat:3}]}},
  };
  const collection = path => ({doc:id=>({get:async()=>{paths.push(path+'/'+id);return {data:()=>docs[path+'/'+id]};},
    collection:child=>collection(path+'/'+id+'/'+child)}),limit:()=>({get:async()=>({docs:[]})})});
  class HttpsError extends Error {constructor(code,message){super(message);this.code=code;}}
  let output={meals:[meal('lunch','Turkey wrap')]};
  const handler=createHandler({getFirestore:()=>({collection}),requireAuth:r=>r.auth.uid,
    enforceRateLimit:async()=>{},parseJsonObject:JSON.parse,HttpsError,
    callGemini:async args=>{prompts.push(args);return JSON.stringify(output);}});
  const data={startDate:'2026-09-17',days:1,coachRequest:'change lunch',currentDate:'2026-09-17',
    currentHour:9,currentMinute:0,pendingPlan:pendingSnapshot(),
    targetSlots:[{date:'2026-09-17',slot:'lunch'}],previousMeals:[]};
  const result = await handler({auth:{uid:'alice'},data});
  assert.equal(result.meals.length,1);
  const ctx=JSON.parse(prompts[0].systemInstruction.split('Context: ')[1]);
  assert.equal(ctx.budgets['2026-09-17'].calories,1000); // 2000 - logged200 - retained800.
  assert.equal(ctx.dailyRemaining['2026-09-17'].calories,1800);
  assert.equal(ctx.targets.calories,2000);
  assert.equal(ctx.pendingPlan.id,'reviewed-v1');
  assert.equal(ctx.pendingPlan.meals.length,3);
  assert.equal(ctx.pendingPlan.meals[1].resolvedIngredients[0].kitchenProductName,'My rice');
  assert.equal(ctx.loggedFoods['2026-09-17'][0].name,'Eggplant');
  assert.ok(paths.every(p=>p.startsWith('users/alice/')));
  // Wrong slots and whole-day output cannot silently replace unrelated meals.
  for (const wrong of [{meals:[meal('dinner')]},proposal('Rice'),
    {meals:[{...meal('lunch'),calories:1002}]}]) {
    output=wrong;
    await assert.rejects(handler({auth:{uid:'alice'},data}),e=>e.code==='failed-precondition');
  }
  await assert.rejects(handler({auth:{uid:'alice'},data:{...data,
    pendingPlan:{...pendingSnapshot(),profileVersion:'stale'}}}),e=>e.code==='failed-precondition');
});
