const test = require("node:test");
const assert = require("node:assert/strict");
const { HttpsError } = require("firebase-functions/v2/https");
const { createMealPlanPreview, validateGoals } = require("./meal_plan_preview");
const { createMealPlanAdjust } = require("./meal_plan_adjust");
const fixture = require("../test/features/ai_coach/fixtures/meal_plan_adjustment.json");
const goals = {calories:2000,protein:150,carbs:200,fat:67};
function request() { return { auth:{uid:"owner"}, data:{schemaVersion:1,message:"Plan my meals today",currentDate:"2026-11-10",goals:{...goals}} }; }
function api(factory = createMealPlanPreview, result = fixture) {
  const calls = [], quotas = [];
  const handler = factory({ HttpsError,
    requireAuth:r => { if (!r.auth) throw new HttpsError("unauthenticated","Sign in"); return r.auth.uid; },
    enforceRateLimit:async (...args)=>quotas.push(args),
    callGemini:async data=>{calls.push(data);return JSON.stringify(result);},parseJsonObject:JSON.parse });
  return {handler,calls,quotas};
}
test("generation uses validated daily goals, practical tolerances and real portions", async () => {
  const backend=api(), input=request();
  const result=await backend.handler(input);
  assert.deepEqual(validateGoals(goals),goals);
  assert.deepEqual(JSON.parse(backend.calls[0].parts[0].text).goals,goals);
  assert.match(backend.calls[0].systemInstruction,/calories within about 5%/);
  assert.match(backend.calls[0].systemInstruction,/protein\/carbs\/fat within about 10%/);
  assert.match(backend.calls[0].systemInstruction,/separately to each date/);
  assert.match(backend.calls[0].systemInstruction,/realistic foods and portions/);
  assert.match(backend.calls[0].systemInstruction,/partial-day\/one-meal/i);
  assert.equal(result.meals.length,4);
  assert.deepEqual(backend.quotas,[["owner","ai"]]);
});
for(const [key,value] of [
  ["calories",-1],["calories",0],["calories",499],["calories",10001],
  ["protein",-1],["protein",0],["protein",.5],["protein",501],
  ["carbs",-1],["carbs",0],["carbs",1501],["fat",-1],["fat",0],["fat",501],
  ["protein",Infinity],["carbs",NaN],["fat",null],["calories","2000"],["fat",true],
]) test(`rejects invalid supplied goal ${key}/${String(value)}`,async()=>{
  const backend=api(), input=request(); input.data.goals[key]=value;
  await assert.rejects(backend.handler(input), e=>e.code==="invalid-argument");
  assert.deepEqual(backend.calls,[]); assert.deepEqual(backend.quotas,[]);
});
test("missing goals are explicitly rejected; server has no independent numeric default", async () => {
  for(const value of [undefined,null,[],{}, {...goals,extra:1}, {calories:2000}]) {
    const backend=api(), input=request(); input.data.goals=value;
    await assert.rejects(backend.handler(input), e=>e.code==="invalid-argument");
    assert.deepEqual(backend.calls,[]); assert.deepEqual(backend.quotas,[]);
  }
});
test("untrusted aggregate totals never replace validated individual meal nutrition", async () => {
  const backend=api(createMealPlanPreview,{...fixture,totals:{calories:1}});
  const result=await backend.handler(request());
  assert.equal(Object.hasOwn(result,"totals"),false);
  assert.equal(result.meals.reduce((sum,m)=>sum+m.nutrition.calories,0),1900);
});
test("goals do not bypass auth or strict meal response validation", async () => {
  const backend=api(), input=request(); delete input.auth;
  await assert.rejects(backend.handler(input), e=>e.code==="unauthenticated");
  const broken=structuredClone(fixture); delete broken.meals[0].nutrition.protein;
  await assert.rejects(api(createMealPlanPreview,broken).handler(request()),e=>e.code==="internal");
});
function currentPlan() { return {...fixture,meals:fixture.meals.map((meal,i)=>({id:`plan-${i}`,...structuredClone(meal)}))}; }
test("recipe replacement receives old macro contribution and fixed meals cannot be rebalanced", async () => {
  const plan=currentPlan();
  const result={schemaVersion:1,replacements:[{mealId:"plan-3",meal:plan.meals[3]}]};
  const backend=api(createMealPlanAdjust,result);
  await backend.handler({auth:{uid:"owner"},data:{schemaVersion:1,message:"I don't like salmon",currentPlan:plan}});
  const sent=JSON.parse(backend.calls[0].parts[0].text);
  assert.deepEqual(sent.replacementMacroBudgets,[{mealId:"plan-3",calories:520,protein:48,carbs:42,fat:18}]);
  assert.deepEqual(sent.fixedMeals.map(m=>m.id),["plan-0","plan-1","plan-2"]);
  assert.match(backend.calls[0].systemInstruction,/unless the user explicitly requests a macro\/calorie change/);
  assert.match(backend.calls[0].systemInstruction,/Never alter fixedMeals to rebalance/);
});
test("class collision updates exactly the conflicting meal, with no provider or recipe output", async () => {
  const plan=currentPlan(), before=structuredClone(plan), backend=api(createMealPlanAdjust);
  const result=await backend.handler({auth:{uid:"owner"},data:{schemaVersion:1,kind:"schedule",message:"I have class at 6:30 PM",currentPlan:plan}});
  assert.deepEqual(result,{schemaVersion:1,timeUpdates:[{mealId:"plan-3",time:"20:00"}]});
  assert.deepEqual(backend.calls,[]); assert.deepEqual(plan,before);
  assert.deepEqual(backend.quotas,[["owner","ai"]]);
});
