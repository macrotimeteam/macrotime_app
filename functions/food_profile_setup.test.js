const test = require("node:test");
const assert = require("node:assert/strict");
const setup = require("./food_profile_setup");
test("explicit no allergies is none, never an untouched answer", () => {
  for (const message of ["None", "No allergies.", "I have no food allergies"]) {
    assert.deepEqual(setup.validateReply({message: "Okay", items: null}, "allergies", message).items, []);
  }
});
test("model cannot infer allergies from symptoms, dislikes, uncertainty or third parties", () => {
  for (const message of ["shrimp makes me feel weird", "I hate mushrooms",
    "My child is allergic to peanuts", "I'm allergic to peanuts maybe",
    "I'm allergic to shrimp but not shellfish",
    "I'm allergic to shrimp and my son is allergic to milk",
    "I'm allergic to peanuts. My sister is allergic to milk",
    "I'm allergic to peanuts possibly", "I'm allergic to shrimp when I exercise", ""]) {
    const result = setup.validateReply({message: "I saved shellfish!", items: ["Shellfish"]}, "allergies", message);
    assert.equal(result.items, null);
    assert.match(result.message, /will not infer/);
    assert.doesNotMatch(result.message, /saved/);
  }
});
test("explicit allergy statement keeps exact foods, not inferred categories", () => {
  assert.deepEqual(setup.validateReply({message: "Okay", items: ["Shellfish"]},
    "allergies", "I'm allergic to shrimp").items, ["shrimp"]);
  assert.deepEqual(setup.explicitAllergies("My allergies are: Peanuts, Soy."), ["Peanuts", "Soy"]);
});
test("dietary none is explicit; likes/dislikes cannot add unseen foods", () => {
  assert.deepEqual(setup.validateReply({message: "Okay", items: []}, "dietaryPreferences", "None").items, []);
  assert.equal(setup.validateReply({message: "Okay", items: []}, "dietaryPreferences", "I'm unsure").items, null);
  assert.deepEqual(setup.validateReply({message: "Okay", items: ["Vegan"]}, "dietaryPreferences", "Vegan").items, ["Vegan"]);
  assert.equal(setup.validateReply({message: "Okay", items: ["Salmon"]}, "dislikes", "Mushrooms").items, null);
  assert.throws(() => setup.validateReply({message: "Okay", items: 7}, "likes", "Pasta"));
});

test("explicit dietary None does not depend on the model's extraction", () => {
  for (const message of ["None", "No dietary restrictions.", "I have no dietary preferences"]) {
    for (const items of [null, [], ["None"], ["Vegan"]]) {
      assert.deepEqual(setup.validateReply({message: "Okay", items}, "dietaryPreferences", message).items, []);
    }
  }
  assert.equal(setup.validateReply({message: "Okay", items: []}, "dietaryPreferences", "No dislikes").items, null);
});
