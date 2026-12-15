"use strict";

// USDA FoodData Central SR Legacy (April 2018), per 100 g of the stated
// preparation. These are the corresponding records from MacroTime's offline
// food search data. Keep only the four nutrients supplied by those records.
const foods = Object.fromEntries([
  [169705, "Dry rolled oats", 389, 16.89, 66.27, 6.9, ["oats", "dry oats", "rolled oats"]],
  [170894, "Plain nonfat Greek yogurt", 59, 10.19, 3.6, .39, ["plain nonfat greek yogurt"]],
  [173424, "Hard-boiled egg", 155, 12.58, 1.12, 10.61, ["hard boiled egg"]],
  [173944, "Banana", 89, 1.09, 22.84, .33, ["banana"]],
  [171688, "Apple", 52, .26, 13.81, .17, ["apple"]],
  [171711, "Blueberries", 57, .74, 14.49, .33, ["blueberries"]],
  [171705, "Avocado", 160, 2, 8.53, 14.66, ["avocado"]],
  [170187, "Walnuts", 654, 15.23, 13.71, 65.21, ["walnuts"]],
  [170557, "Roasted unsalted pumpkin seed kernels", 574, 29.84, 14.71, 49.05, ["roasted unsalted pumpkin seed kernels"]],
  [171477, "Cooked roasted chicken breast", 165, 31.02, 0, 3.57, ["cooked chicken breast", "cooked roasted chicken breast"]],
  [171998, "Cooked wild salmon", 182, 25.44, 0, 8.13, ["cooked wild salmon"]],
  [171986, "Canned light tuna in water", 116, 25.51, 0, .82, ["canned light tuna in water"]],
  [172475, "Firm tofu (soy), uncooked weight", 144, 17.27, 2.78, 8.72, ["firm tofu"]],
  [172421, "Cooked lentils", 116, 9.02, 20.13, .38, ["cooked lentils"]],
  [173735, "Cooked black beans", 132, 8.86, 23.71, .54, ["cooked black beans"]],
  [173757, "Cooked chickpeas", 164, 8.86, 27.42, 2.59, ["cooked chickpeas"]],
  [168878, "Cooked white rice", 130, 2.69, 28.17, .28, ["cooked white rice"]],
  [168917, "Cooked quinoa", 120, 4.4, 21.3, 1.92, ["cooked quinoa"]],
  [168483, "Baked sweet potato", 90, 2.01, 20.71, .15, ["baked sweet potato"]],
  [170379, "Raw broccoli", 34, 2.82, 6.64, .37, ["broccoli", "raw broccoli"]],
  [168462, "Raw spinach", 23, 2.86, 3.63, .39, ["spinach", "raw spinach"]],
  [170393, "Raw carrots", 41, .93, 9.58, .24, ["carrots", "raw carrots"]],
  [171413, "Olive oil", 884, 0, 0, 100, ["olive oil"]],
].map(([fdcId, name, calories, protein, carbs, fat, kitchenNames]) => [
  fdcId, { fdcId, name, per100g: { calories, protein, carbs, fat }, kitchenNames },
]));

// Each ingredient has a usual portion and a range for fitting, all in grams.
const recipes = {
  breakfast: [
    ["Greek Yogurt, Banana & Blueberry Oats", [[169705, 55, 25, 95], [170894, 240, 100, 360], [173944, 100, 50, 160], [171711, 60, 25, 120], [170187, 15, 3, 28]],
      ["Cook the oats with water on the stovetop. Spoon on the yogurt, sliced banana, blueberries, and walnuts."], ["stovetop"]],
    ["Banana & Pumpkin Seed Oatmeal", [[169705, 65, 30, 110], [173944, 100, 45, 160], [170557, 28, 10, 50], [171711, 80, 30, 140]],
      ["Cook the oats in water on the stovetop, then top with sliced banana, blueberries, and pumpkin seeds."], ["stovetop"]],
    ["Avocado & Egg Rice Bowl", [[173424, 100, 50, 150], [168878, 150, 70, 280], [171705, 70, 25, 115], [168462, 45, 20, 90]],
      ["Slice the hard-boiled eggs and avocado. Serve over cooked rice and the washed spinach."], []],
    ["Sweet Potato & Black Bean Breakfast Bowl", [[168483, 180, 80, 310], [173735, 130, 65, 230], [171705, 65, 20, 105], [170557, 15, 3, 30]],
      ["Split the baked sweet potato and top it with the cooked black beans, sliced avocado, and pumpkin seeds."], []],
    ["Blueberry Banana Yogurt Bowl", [[170894, 240, 100, 400], [171711, 100, 40, 170], [173944, 120, 55, 180], [170557, 20, 6, 40]],
      ["Spoon the yogurt into a bowl. Add blueberries, sliced banana, and pumpkin seeds."], []],
  ],
  lunch: [
    ["Chicken, Quinoa & Spinach Bowl", [[171477, 155, 70, 260], [168917, 160, 65, 290], [168462, 60, 20, 95], [170393, 80, 30, 140], [171413, 14, 2, 30]],
      ["Slice the cooked chicken. Toss cooked quinoa with washed spinach, shredded carrots, and olive oil, then add the chicken."], []],
    ["Tuna, White Rice & Avocado Bowl", [[171986, 130, 55, 210], [168878, 175, 65, 300], [171705, 65, 20, 115], [168462, 45, 20, 95]],
      ["Drain the tuna. Serve it with cooked rice, sliced avocado, and washed spinach."], []],
    ["Lentil, Quinoa & Carrot Salad", [[172421, 175, 70, 285], [168917, 155, 65, 275], [170393, 90, 40, 160], [170557, 24, 6, 50], [171413, 12, 2, 25]],
      ["Toss cooked lentils and quinoa with shredded carrots. Dress with olive oil and add pumpkin seeds."], []],
    ["Tofu, Rice & Broccoli Bowl", [[172475, 175, 75, 270], [168878, 155, 65, 290], [170379, 110, 45, 180], [171413, 10, 2, 23]],
      ["Pat the tofu dry and cut it into cubes. Sear the tofu and broccoli in olive oil on the stovetop, then serve with cooked rice."], ["stovetop"]],
    ["Chickpea & Avocado Quinoa Salad", [[173757, 165, 65, 270], [168917, 130, 65, 260], [171705, 75, 25, 125], [168462, 55, 20, 95], [170557, 20, 5, 45]],
      ["Combine cooked chickpeas and quinoa with sliced avocado, washed spinach, and pumpkin seeds."], []],
  ],
  dinner: [
    ["Chicken, Sweet Potato & Carrots", [[171477, 160, 70, 270], [168483, 210, 85, 370], [170393, 115, 40, 170], [171413, 16, 2, 32]],
      ["Slice the cooked chicken and baked sweet potato. Serve with shredded carrots and a drizzle of olive oil."], []],
    ["Salmon, Rice & Broccoli", [[171998, 160, 65, 270], [168878, 185, 70, 330], [170379, 130, 50, 220], [171413, 10, 2, 24]],
      ["On the stovetop, cook the broccoli with the olive oil until tender. Serve with the previously cooked salmon and rice."], ["stovetop"]],
    ["Black Beans, Rice & Avocado", [[173735, 185, 70, 295], [168878, 160, 65, 300], [171705, 75, 25, 120], [168462, 45, 20, 90], [170557, 22, 5, 45]],
      ["Top cooked rice with cooked black beans, sliced avocado, washed spinach, and pumpkin seeds."], []],
    ["Tofu, Sweet Potato & Chickpea Bowl", [[172475, 175, 75, 270], [168483, 200, 80, 340], [173757, 110, 45, 220], [170379, 110, 45, 180], [171413, 12, 2, 28]],
      ["Sear cubed tofu and broccoli in olive oil on the stovetop. Serve with baked sweet potato and cooked chickpeas."], ["stovetop"]],
    ["Lentil & Sweet Potato Bowl", [[172421, 190, 80, 300], [168483, 210, 90, 340], [168462, 55, 25, 100], [170557, 27, 7, 50], [171413, 10, 2, 23]],
      ["Top the baked sweet potato with cooked lentils, washed spinach, and pumpkin seeds. Finish with olive oil."], []],
  ],
  snack: [
    ["Greek Yogurt & Blueberries", [[170894, 170, 65, 300], [171711, 85, 25, 140]],
      ["Spoon the yogurt into a bowl and top with blueberries."], []],
    ["Apple & Walnuts", [[171688, 150, 55, 200], [170187, 24, 5, 45]],
      ["Slice the apple and serve with the walnuts."], []],
    ["Banana & Pumpkin Seeds", [[173944, 110, 45, 160], [170557, 25, 5, 40]],
      ["Slice the banana and serve with pumpkin seeds."], []],
    ["Chickpeas & Carrot Sticks", [[173757, 100, 40, 155], [170393, 80, 30, 140], [171413, 7, 1, 13]],
      ["Dress the cooked chickpeas with olive oil and serve with carrot sticks."], []],
  ],
};

module.exports = { foods, recipes };
