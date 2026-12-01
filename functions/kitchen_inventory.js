"use strict";

const positive = value => Number.isFinite(value) && value > 0 && value <= 1000000 ? value : null;

const massUnits = { grams: ["g", 1], kilograms: ["kg", 1000], ounces: ["oz", 28.349523125],
  pounds: ["lb", 453.59237] };
const otherUnits = { count: "count", milliliters: "mL", liters: "L" };

async function accountKitchen(reference) {
  for (let attempt = 0; attempt < 2; attempt++) {
    const header = (await reference.get()).data();
    if (!header) return null;
    const { revision, chunks } = header;
    if (typeof revision !== "string" || !Number.isInteger(chunks) || chunks < 1 || chunks > 5) {
      throw Error("invalid Kitchen storage");
    }
    const parts = await Promise.all(Array.from({ length: chunks }, (_, index) =>
      reference.collection("chunks").doc(String(index)).get().then(part => part.data())));
    if (!parts.every(part => part?.revision === revision && typeof part.value === "string")) continue;
    const snapshot = JSON.parse(parts.map(part => part.value).join(""));
    if (snapshot.version !== 1 || !Array.isArray(snapshot.items) || snapshot.items.length > 200) {
      throw Error("invalid Kitchen inventory");
    }
    return snapshot.items.map(item => {
      const mass = Object.hasOwn(massUnits, item?.unit) ? massUnits[item.unit] : null;
      const label = mass?.[0] ?? (Object.hasOwn(otherUnits, item?.unit) ? otherUnits[item.unit] : null);
      if (typeof item?.id !== "string" || !item.id || item.id.length > 160 ||
          typeof item.name !== "string" || !item.name.trim() ||
          !Number.isFinite(item.quantity) || item.quantity <= 0 || !label) {
        throw Error("invalid Kitchen item");
      }
      return {
        id: item.id, name: item.name.trim().slice(0, 200),
        quantity: `${item.quantity} ${label}`, displayUnit: label,
        weightGrams: mass ? positive(item.quantity * mass[1]) : null,
        count: item.unit === "count" ? positive(item.quantity) : null,
      };
    });
  }
  throw Error("Kitchen inventory changed");
}

// The signed-in app writes the versioned account snapshot. Older releases
// used individual Kitchen documents, which still serve as a fallback.
async function readKitchenInventory(user, { preferAccount = true } = {}) {
  if (preferAccount) {
    const account = await accountKitchen(user.collection("app_data").doc("kitchen"));
    if (account !== null) return account;
  }
  const { docs } = await user.collection("kitchen").limit(201).get();
  if (docs.length > 200) throw Error("Kitchen inventory exceeds planning limit");
  return docs.map(doc => {
    const item = doc.data();
    return {
      id: doc.id,
      name: String(item.name ?? "").slice(0, 200),
      quantity: String(item.quantity ?? "").slice(0, 200),
      displayUnit: String(item.displayUnit ?? "").slice(0, 30),
      weightGrams: positive(item.weightGrams),
      count: positive(item.count),
    };
  }).filter(item => item.name);
}

module.exports = { readKitchenInventory };
