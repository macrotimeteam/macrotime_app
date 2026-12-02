const { test } = require("node:test");
const assert = require("node:assert/strict");
const { readProductPhoto } = require("./product_photo");

test("product recognition preserves variant and legible barcode without inventing nutrition", () => {
  assert.deepEqual(readProductPhoto({
    kind: "product", confidence: "high", name: "Vanilla yogurt", brand: "Example Brand",
    barcode: "0034000470693", calories: 500,
  }), {
    kind: "product", confidence: "high", name: "Vanilla yogurt", brand: "Example Brand",
    barcode: "0034000470693",
  });
});

test("ambiguous identities and malformed barcodes are discarded", () => {
  assert.equal(readProductPhoto({ kind: "product", confidence: "uncertain", name: "Yogurt" }), null);
  assert.deepEqual(readProductPhoto({
    kind: "product", confidence: "high", name: "Yogurt", barcode: "0034000470694",
  }), { kind: "product", confidence: "high", name: "Yogurt" });
});
