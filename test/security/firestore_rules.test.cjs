// Run with the Firestore emulator and NODE_PATH pointing at external test tooling.
const {test, before, after} = require('node:test');
const fs = require('node:fs');
const {initializeTestEnvironment, assertSucceeds, assertFails} = require('@firebase/rules-unit-testing');
const {doc, setDoc, getDoc, updateDoc, deleteDoc} = require('firebase/firestore');
if (!process.env.FIRESTORE_EMULATOR_HOST) throw Error('Local emulator required; never run against a live project.');
let env;
before(async () => { env = await initializeTestEnvironment({projectId: 'demo-macrotime-grocery',
  firestore: {rules: fs.readFileSync('firestore.rules','utf8')}}); });
after(async () => { await env?.cleanup(); });
const run = () => ({status:'draft', source:'manual', items:{}, acceptedMeals:[]});
test('grocery lists are owner-only; public and other users cannot read or write', async () => {
  const alice = env.authenticatedContext('alice').firestore();
  const bob = env.authenticatedContext('bob').firestore();
  const guest = env.unauthenticatedContext().firestore();
  const path = 'users/alice/grocery_lists/owner-test';
  await assertSucceeds(setDoc(doc(alice,path),run()));
  await assertSucceeds(getDoc(doc(alice,path)));
  for (const db of [bob,guest]) {
    await assertFails(getDoc(doc(db,path)));
    await assertFails(setDoc(doc(db,path),run()));
    await assertFails(updateDoc(doc(db,path),{status:'shopping'}));
    await assertFails(deleteDoc(doc(db,path)));
  }
});
test('grocery bounds and completed-run immutability reject invalid queued edits', async () => {
  const db = env.authenticatedContext('alice').firestore(); const ref = doc(db,'users/alice/grocery_lists/bounds');
  await assertFails(setDoc(ref,{...run(),items:Object.fromEntries(Array.from({length:81},(_,i)=>[i,{}]))}));
  await assertFails(setDoc(ref,{...run(),acceptedMeals:Array(10).fill({})}));
  await assertFails(setDoc(ref,{...run(),status:'completed'}));
  await assertSucceeds(setDoc(ref,run()));
  await assertSucceeds(updateDoc(ref,{status:'shopping'}));
  await assertSucceeds(updateDoc(ref,{status:'completed'}));
  await assertFails(updateDoc(ref,{status:'shopping'}));
  await assertFails(updateDoc(ref,{'items.late':{purchased:true}}));
});
test('Kitchen, Food Profile and Meal Log remain private; default deny stays intact', async () => {
  const alice=env.authenticatedContext('alice').firestore(), bob=env.authenticatedContext('bob').firestore();
  for(const path of ['users/alice/kitchen/rice','users/alice/profile/food_preferences','users/alice/meal_logs/2026-09-17']) {
    await assertSucceeds(setDoc(doc(alice,path),{name:'test'}));
    await assertFails(getDoc(doc(bob,path))); await assertFails(setDoc(doc(bob,path),{name:'changed'}));
  }
  await assertFails(setDoc(doc(alice,'ai_usage/alice'),{}));
  await assertFails(setDoc(doc(alice,'unknown/private'),{}));
});
test('account snapshots and their chunks are private across signed-in accounts', async () => {
  const owner = env.authenticatedContext('alice').firestore();
  const unrelated = [env.authenticatedContext('bob').firestore(),
    env.unauthenticatedContext().firestore()];
  for (const path of ['users/alice/app_data/meals',
    'users/alice/app_data/meals/chunks/0', 'users/alice/onboarding/initial']) {
    await assertSucceeds(setDoc(doc(owner, path), {sample: true}));
    await assertSucceeds(getDoc(doc(owner, path)));
    for (const db of unrelated) {
      await assertFails(getDoc(doc(db, path)));
      await assertFails(setDoc(doc(db, path), {sample: false}));
      await assertFails(deleteDoc(doc(db, path)));
    }
  }
});
const recipe = (patch={}) => ({createdBy:'alice', name:'Chicken and Rice Bowl', source:'ai', servings:1,
  searchTokens:['chicken','rice'], baselineNutrition:{calories:750,protein:65,carbs:85,fat:16},
  ingredients:[{id:'ingredient0',name:'chicken breast',amount:180,unit:'g'}],
  instructions:[{stepNumber:1,text:'Cook the chicken.',ingredientRefs:['ingredient0']}], ...patch});
test('shared meal recipes are readable by signed-in users and never editable', async () => {
  const alice=env.authenticatedContext('alice').firestore(), bob=env.authenticatedContext('bob').firestore();
  const guest=env.unauthenticatedContext().firestore();
  const path='meal_recipes/shared-bowl';
  await assertSucceeds(setDoc(doc(alice,path),recipe()));
  // Any signed-in user can search and cook it; an anonymous client cannot.
  await assertSucceeds(getDoc(doc(bob,path)));
  await assertFails(getDoc(doc(guest,path)));
  await assertFails(setDoc(doc(guest,'meal_recipes/anon'),recipe({createdBy:'guest'})));
  // Nobody rewrites or deletes a recipe another user may be cooking from.
  await assertFails(updateDoc(doc(bob,path),{name:'Hijacked'}));
  await assertFails(updateDoc(doc(alice,path),{name:'Renamed'}));
  await assertFails(deleteDoc(doc(alice,path)));
  await assertFails(deleteDoc(doc(bob,path)));
  // createdBy has to be the caller.
  await assertFails(setDoc(doc(bob,'meal_recipes/spoofed'),recipe({createdBy:'alice'})));
});
test('meal recipe bounds reject unusable or oversized shared records', async () => {
  const db=env.authenticatedContext('alice').firestore();
  const at = id => doc(db,`meal_recipes/${id}`);
  await assertFails(setDoc(at('noname'),recipe({name:''})));
  await assertFails(setDoc(at('longname'),recipe({name:'x'.repeat(161)})));
  await assertFails(setDoc(at('noingredients'),recipe({ingredients:[]})));
  await assertFails(setDoc(at('toomany'),recipe({ingredients:Array(13).fill({name:'x',amount:1,unit:'g'})})));
  await assertFails(setDoc(at('toomanysteps'),recipe({instructions:Array(31).fill({stepNumber:1,text:'x'})})));
  await assertFails(setDoc(at('toomanytokens'),recipe({searchTokens:Array(31).fill('x')})));
  await assertFails(setDoc(at('badsource'),recipe({source:'scraped'})));
  await assertFails(setDoc(at('badservings'),recipe({servings:0})));
  await assertFails(setDoc(at('nonutrition'),recipe({baselineNutrition:'none'})));
  await assertSucceeds(setDoc(at('valid'),recipe()));
});
