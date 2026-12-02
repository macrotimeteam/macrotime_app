const productPhotoInstruction =
  "If the image shows an identifiable packaged food, return kind product, confidence high, " +
  "the specific product name including the visible flavor or variant, and brand only if visible. " +
  "Return barcode only if every digit is legible in the image. A bare Nutrition Facts panel " +
  "or a generic package is insufficient to identify a product. Do not estimate package " +
  "nutrition from a picture of the front. For prepared food use the meal response instead.";

function readProductPhoto(parsed) {
  if (parsed.kind !== "product" || parsed.confidence !== "high") return null;
  const shortText = (value, max) =>
    typeof value === "string" && value.trim().length <= max ? value.trim() : "";
  const name = shortText(parsed.name, 120);
  if (!name) return null;
  const brand = shortText(parsed.brand, 80);
  const barcode = shortText(parsed.barcode, 14);
  return {
    confidence: "high", kind: "product", name,
    ...(brand ? { brand } : {}),
    ...(validProductBarcode(barcode) ? { barcode } : {}),
  };
}

function validProductBarcode(code) {
  if (!/^(?:\d{8}|\d{12,14})$/.test(code)) return false;
  let total = 0;
  for (let i = code.length - 2, weight = 3; i >= 0; i--, weight = 4 - weight) {
    total += Number(code[i]) * weight;
  }
  return (10 - total % 10) % 10 === Number(code.at(-1));
}

module.exports = { productPhotoInstruction, readProductPhoto };
