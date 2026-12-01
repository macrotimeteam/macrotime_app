"use strict";

// Published default menu servings. Keep each variant tied to its own label.
const source = { name: "In-N-Out Burger", url: "https://www.in-n-out.com/menu/nutrition-info" };
const menu = [
  ["double-double", "Double-Double", "1 burger (287 g)", [610, 34, 42, 34, 15, 0, 110, 1670, 2, 9]],
  ["double-double-protein-style", "Double-Double Protein Style", "1 burger (289 g)", [460, 30, 12, 32, 15, 0, 110, 1390, 2, 7]],
  ["cheeseburger", "Cheeseburger", "1 burger (229 g)", [430, 20, 39, 21, 10, 0, 55, 1080, 2, 8]],
  ["hamburger", "Hamburger", "1 burger (209 g)", [360, 16, 38, 16, 5, 0, 35, 670, 2, 8]],
  ["fries", "French Fries", "1 order (125 g)", [360, 6, 49, 15, 1.5, 0, 0, 150, 6, 0]],
].map(([id, name, serving, values]) => ({ id: `in-n-out-${id}`, name: `${source.name} ${name}`,
  serving, source, nutrition: Object.fromEntries(["calories", "protein", "carbs", "fat", "saturatedFat",
    "transFat", "cholesterol", "sodium", "fiber", "totalSugars"].map((key, i) => [key, values[i]])) }));

function findRestaurantFoods(query) {
  const text = query.toLowerCase().replace(/[^a-z0-9]+/g, " ");
  if (!/\bin (?:n|and) out\b/.test(text)) return [];
  const variants = /\b(?:animal style|extra|no bun|mustard|ketchup|no spread|without)\b/.test(text);
  if (variants) return [];
  if (/\b(?:double double|2x2)\b/.test(text)) {
    return [menu[/\bprotein style\b/.test(text) ? 1 : 0]];
  }
  if (/\bprotein style\b/.test(text)) return [];
  if (/\bcheeseburger\b/.test(text)) return [menu[2]];
  if (/\bhamburger\b/.test(text)) return [menu[3]];
  if (/\bfries\b/.test(text)) return [menu[4]];
  return [];
}

module.exports = { findRestaurantFoods };
