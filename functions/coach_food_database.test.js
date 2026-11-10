const test = require('node:test');
const assert = require('node:assert/strict');
const { foodRecord, createFoodDatabase } = require('./coach_food_database');
const raw = () => ({ fdcId: 123, description: 'Chicken, cooked', dataType: 'Foundation', foodNutrients: [
  { nutrientId: 1008, value: 165, unitName: 'KCAL' }, { nutrientId: 1003, value: 31, unitName: 'G' },
  { nutrientId: 1005, value: 0, unitName: 'G' }, { nutrientId: 1004, value: 3.6, unitName: 'G' },
] });
test('USDA macro values remain per 100g, including explicit zero carbohydrates', () => {
  assert.deepEqual(foodRecord(raw()).per100g, { calories: 165, protein: 31, carbs: 0, fat: 3.6 });
  const details = raw(); details.foodNutrients = details.foodNutrients.map(n => ({ nutrient: { id: n.nutrientId, unitName: n.unitName }, amount: n.value }));
  assert.deepEqual(foodRecord(details), foodRecord(raw()));
});
for (const mutate of [r => { r.foodNutrients.pop(); }, r => { r.foodNutrients[0].unitName = 'kJ'; },
  r => { r.foodNutrients[1].value = NaN; }, r => { r.dataType = 'Branded'; }, r => { r.fdcId = '123'; }]) {
  test(`incomplete/ambiguous database nutrition is rejected: ${mutate}`, () => {
    const record = raw(); mutate(record); assert.equal(foodRecord(record), null);
  });
}
test('database search/details use fixed endpoints and never model-controlled URLs', async () => {
  const urls = [];
  const api = createFoodDatabase({ key: () => 'test-placeholder', fetchImpl: async url => {
    urls.push(url); return { ok: true, json: async () => url.pathname.endsWith('search') ? { foods: [raw()] } : raw() };
  } });
  const found = await api.search('chicken cooked', 1000), detail = await api.get(123, 1000);
  assert.deepEqual(found, [detail]);
  assert.equal(urls[0].host, 'api.nal.usda.gov'); assert.equal(urls[0].searchParams.get('dataType'), 'Foundation,SR Legacy');
  assert.equal(urls[1].pathname, '/fdc/v1/food/123');
});
test('database HTTP failures never produce invented food values', async () => {
  const api = createFoodDatabase({ key: () => 'test-placeholder', fetchImpl: async () => ({ ok: false }) });
  await assert.rejects(api.search('chicken', 1000));
});
