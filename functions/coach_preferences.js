"use strict";

const operations = ["like", "dislike", "forget_food", "add_equipment", "remove_equipment", "set_equipment"];
const key = value => value.trim().replace(/\s+/g, " ").toLowerCase();

function applyPreferenceChanges(previous, changes, { maxFoods = 100 } = {}) {
  let { likes = [], dislikes = [], equipment = null } = previous ?? {};
  likes = [...likes];
  dislikes = [...dislikes];
  equipment = equipment == null ? null : [...equipment];
  for (const { operation, items } of changes) {
    const selected = new Set(items.map(key));
    const remove = values => values.filter(value => !selected.has(key(value)));
    if (operation === "like" || operation === "dislike" || operation === "forget_food") {
      likes = remove(likes);
      dislikes = remove(dislikes);
      if (operation === "like") likes.push(...items);
      if (operation === "dislike") dislikes.push(...items);
    } else {
      const available = remove(equipment ?? []);
      if (operation === "remove_equipment") equipment = available;
      if (operation === "add_equipment") equipment = [...available, ...items];
      if (operation === "set_equipment") equipment = [...items];
    }
  }
  if (likes.length > maxFoods || dislikes.length > maxFoods || (equipment?.length ?? 0) > 100) throw Error("preference limit");
  return { likes, dislikes, equipment };
}

module.exports = { operations, applyPreferenceChanges };
